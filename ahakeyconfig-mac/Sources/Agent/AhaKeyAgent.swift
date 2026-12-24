import AhaKeyConfigShared
import CoreBluetooth
import AppKit
import Darwin
import Foundation
import os.log

private let log = Logger(subsystem: "labs.aha.ahakeyconfig.agent", category: "BLE")

/// 设备 8 字节状态解析结果。
///
/// 与 Sources/BLE/AhaKeyProtocol.swift 的 `AhaKeyDeviceStatus` 保持同构；
/// Agent 是独立 target，不共享源码，所以这里内联一份极简解析器。
struct AgentDeviceStatus: Equatable {
    let battery: Int
    let signal: Int
    let firmwareMain: Int
    let firmwareSub: Int
    let workMode: Int
    let lightMode: Int
    let switchState: Int
}

/// 轻量 BLE 守护进程：维持连接 + 接收 Unix socket 命令 → 发送 LED 状态 / 回传拨杆状态
final class AhaKeyAgent: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var commandNotificationFramer = DeviceNotificationFramer()
    private var notifyNotificationFramer = DeviceNotificationFramer()
    private var lastUUID: UUID?
    private var timedOutKnownUUID: UUID?
    private var connectionAttempt = BLEConnectionAttemptGuard()
    private let pairingDirectory = MacPairingDirectory()
    private var connectionDeadline: DispatchWorkItem?
    private let serviceUUID = CBUUID(string: "7340")
    private let deviceInfoServiceUUID = CBUUID(string: "180A")
    private let hidServiceUUID = CBUUID(string: "1812")
    private let batteryServiceUUID = CBUUID(string: "180F")
    private let commandCharUUID = CBUUID(string: "7343")
    private let notifyCharUUID = CBUUID(string: "7344")
    private var connectedPeripheralPollTimer: DispatchSourceTimer?
    /// 设备名前缀白名单：官方 "AhaKey" 及 vibe coding 固件的 "vibe code"（与主 App 保持一致）。
    private let deviceNamePrefixes = ["AhaKey", "vibe code"]
    private let socketPath: String
    /// 单实例锁 fd，进程存活期间保持打开。
    private var instanceLockFd: Int32?

    private func matchesDeviceName(_ name: String?) -> Bool {
        guard let lower = name?.lowercased() else { return false }
        return deviceNamePrefixes.contains { lower.hasPrefix($0.lowercased()) }
    }

    private let header: [UInt8] = [0xAA, 0xBB]
    private let trailer: [UInt8] = [0xCC, 0xDD]

    // MARK: 缓存（供 hook 查询使用）
    /// 最新 switchState（0=auto, 1=manual），未知时 nil
    private(set) var cachedSwitchState: UInt8?
    /// 最新 lightMode
    private(set) var cachedLightMode: UInt8?
    /// 只用近期实体状态同步 Kimi 新会话默认模式，超时后的旧 AUTO 不继续生效。
    private var lastDeviceStatusAt: Date?
    /// 等待下一次 status 回包的回调队列（用于 querySwitchState）
    private var statusWaiters = AgentStatusQueries()
    private var connectionGeneration: UInt64 = 0
    private var connectionSessionID: UUID?
    private var pendingRSSIRead: (id: UUID, fd: Int32)?
    private var presentationSession: AgentPresentationSession!
    private var foregroundReceiver: WS3ForegroundReceiver?
    private func receiveForeground(_ update: WS3ForegroundUpdate) -> Bool {
        if foregroundReceiver == nil {
            foregroundReceiver = WS3ForegroundReceiver(context: { [weak self] in self?.presentationSession.foregroundContext },
                apply: { [weak self] in self?.presentationSession.setForegroundTerminal($0) })
        }
        return foregroundReceiver?.receive(update) ?? false
    }
    private var presentationPoisoned = false
    private let legacyCommandDrain = AgentLegacyCommandDrain()
    private var presentationDrainID: UUID?
    private var presentationDraining: Bool { presentationDrainID != nil }
    private struct PresentationRead {
        let id: UUID
        let generation: UInt64
        let request: Data
        let completion: (Result<Data, Error>) -> Void
    }
    private var pendingPresentationRead: PresentationRead?
    private var presentationReplyBytes = 0
    private var presentationReplyCommands: Set<UInt8> = []
    private var workspaceSleepObserver: NSObjectProtocol?
    private struct ApprovalRead {
        let id: UUID
        let generation: UInt64
        let command: UInt8
        let completion: (Data?) -> Void
    }
    private var pendingApprovalRead: ApprovalRead?
    private var approvalChannelReady = true
    private var approvalRequestID: UUID?
    private var approvalDrainToken: UUID?
    private var approvalWaiters: [([String: Any]) -> Void] = []
    private var nativePermissionTerminationInProgress = false
    static func desktopAuthority(terminating: Bool, enabled: Bool, reply: [String: Any]?) -> CodexDesktopLeverCoordinator.Authority {
        guard !terminating, enabled else { return .unmanaged }
        if ApprovalBindingPolicy.effectiveSwitchState(reply) == 0 { return .verifiedAutomatic }
        if let reply, reply["leverAction"] != nil {
            return ApprovalBindingPolicy.assignedAction(in: reply) == .manual ? .manual : .unmanaged
        }
        if reply?["physicalSwitchState"] as? Int == 1 { return .manual }
        return .unmanaged
    }
    /// Only the weak reference crosses executors; Agent access stays on main.
    private final class DesktopAuthorityRelay: @unchecked Sendable {
        private weak var agent: AhaKeyAgent?
        init(_ agent: AhaKeyAgent) { self.agent = agent }
        func read(client: ApprovalAutomationControl.Client = .codex) async -> CodexDesktopLeverCoordinator.Authority {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    guard let agent = self.agent, !agent.nativePermissionTerminationInProgress, ApprovalAutomationControl.isEnabled(client) else { continuation.resume(returning: .unmanaged); return }
                    agent.queryApprovalStatus { reply in
                        continuation.resume(returning: AhaKeyAgent.desktopAuthority(
                            terminating: agent.nativePermissionTerminationInProgress,
                            enabled: ApprovalAutomationControl.isEnabled(client), reply: reply))
                    }
                }
            }
        }
    }
    private lazy var desktopAuthorityRelay = DesktopAuthorityRelay(self)
    private lazy var codexDesktopLever = CodexDesktopLeverAgent(authority: { [relay = desktopAuthorityRelay] in
        await relay.read()
    })
    private lazy var kimiDesktopLever = KimiDesktopLeverAgent(authority: { [relay = desktopAuthorityRelay] in
        switch await relay.read(client: .kimi) {
        case .verifiedAutomatic: return .automatic
        case .manual: return .manual
        case .unmanaged: return .unmanaged
        }
    })
    /// 工具完成 / 用户提交等短暂态的自动回落。
    private var statusPollTimer: DispatchSourceTimer?
    private var pendingStateReset: DispatchWorkItem?
    private var hookStateDelivery = AgentHookStateDelivery()

    // MARK: 看门狗（Claude Code 手动停止任务时 Stop hook 不触发，超时后自动归位）
    /// 最近一次 hook 发来状态命令的时间（nil = 尚未收到）
    private var lastHookStateAt: Date?
    /// 最近一次我们主动发给键盘的 LED 状态
    private var lastSentState: UInt8 = 0
    private let processDetector = ProcessDetector(pollInterval: 15)
    private var didLogWatchdogHold = false
    private var watchdogTimer: DispatchSourceTimer?

    /// 各活跃态超时时长（秒）：
    ///   1=PermissionRequest / 7=UserPromptSubmit → 30s（等待阶段，手动停止后无 hook 跟进）
    ///   其余工具执行态 → 60s（工具可能运行较久，避免误触发）
    private func watchdogTimeout(for state: UInt8) -> Double {
        switch state {
        case 1, 7: return 30   // PermissionRequest / UserPromptSubmit：短超时
        default:   return 60   // PreToolUse / PostToolUse / SessionStart / TaskCompleted
        }
    }

    private static var liveStateCoalescer = LiveStateWriteCoalescer()
    private var lastLoggedStatus: AgentDeviceStatus?

    var onLog: ((String) -> Void)?

    init(socketPath: String = "/tmp/ahakey.sock") {
        self.socketPath = socketPath
        // 旧版虚拟拨杆的持久化值不得再影响实体拨杆的批准行为。
        UserDefaults.standard.removeObject(forKey: "labs.aha.ahakeyconfig.agent.userSwitchOverride")
        super.init()
        presentationSession = AgentPresentationSession(exchange: { [weak self] data in
            guard let self else { throw WS3PresentationError.unavailable }
            return try await self.exchangePresentation(data)
        }, sendSingleDefault: { [weak self] in self?.sendPresentationDefault() ?? false }, onFault: { [weak self] in
            self?.poisonPresentationConnection()
        })
        workspaceSleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.poisonPresentationConnection() }
        central = CBCentralManager(delegate: self, queue: nil)
    }

    deinit {
        connectedPeripheralPollTimer?.cancel()
        if let workspaceSleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceSleepObserver) }
    }

    // MARK: - Public

    func sendState(_ state: UInt8) {
        pendingStateReset?.cancel()
        pendingStateReset = nil
        deliverHookState(state)
    }

    private func deliverHookState(_ state: UInt8) {
        guard !presentationPoisoned, connectionLock.holdsLock, let commandChar, let peripheral else {
            emit("LED 状态 \(state): 未连接")
            return
        }
        hookStateDelivery.submit(state,
            presentationBlocked: presentationDraining || !presentationSession.allowsLegacySingle,
            approvalBusy: approvalRequestID != nil) { value in
            let data = Data(header + [0x90, value] + trailer)
            let wt: CBCharacteristicWriteType =
                commandChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            writeLegacy(data, peripheral: peripheral, characteristic: commandChar, type: wt)
            emit("→ LED 状态 \(value): \(data.map { String(format: "%02X", $0) }.joined(separator: " "))")
        }
        lastSentState = state
        Self.writeLiveState(stateValue: state)
    }

    private var displayedFirmwareCatalogKey: String?

    /// 把 agent 当前对键盘的认知（最近一次 hook 发送的 stateValue + BLE 上报的电量/灯效/拨杆/模式）
    /// merge-write 到共享文件，供主 App 在 agent 拥有 BLE 时读取实时状态。
    /// 任意调用方只传自己负责更新的字段；未传的字段保留文件中的旧值。
    static func writeLiveState(stateValue: UInt8? = nil,
                               battery: UInt8? = nil,
                               lightMode: UInt8? = nil,
                               switchState: UInt8? = nil,
                               workMode: UInt8? = nil,
                               firmwareMain: UInt8? = nil,
                               firmwareSub: UInt8? = nil,
                               firmwareCatalogKey: String? = nil,
                               resetFirmwareCatalogKey: Bool = false,
                               device: ConnectedKeyboardIdentity? = nil,
                               resetDevice: Bool = false,
                               directoryURL: URL? = nil) {
        let dir = directoryURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AhaKeyConfig", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("current-ide-state.json")
        var obj: [String: Any] = [:]
        if let existing = try? Data(contentsOf: url),
           let parsed = (try? JSONSerialization.jsonObject(with: existing)) as? [String: Any] {
            obj = parsed
        }
        if resetDevice {
            for key in ["deviceUUID", "deviceName", "battery", "lightMode", "lightModeTs", "switchState", "workMode",
                        "firmwareMain", "firmwareSub", "firmwareCatalogKey"] {
                obj.removeValue(forKey: key)
            }
            liveStateCoalescer = LiveStateWriteCoalescer()
        }
        if let device {
            obj["deviceUUID"] = device.uuid.uuidString
            obj["deviceName"] = device.name
        }
        if resetFirmwareCatalogKey { obj.removeValue(forKey: "firmwareCatalogKey") }
        if let key = FirmwareIdentityDisplay.validKey(firmwareCatalogKey) { obj["firmwareCatalogKey"] = key }
        let now = Date().timeIntervalSince1970
        if let s = stateValue {
            obj["stateValue"] = Int(s)
            obj["stateTs"] = now
        }
        if let battery { obj["battery"] = Int(battery) }
        if let firmwareMain, let firmwareSub {
            obj["firmwareMain"] = Int(firmwareMain)
            obj["firmwareSub"] = Int(firmwareSub)
        }
        if let lm = lightMode {
            obj["lightMode"] = Int(lm)
            obj["lightModeTs"] = now
        }
        if let sw = switchState {
            obj["switchState"] = Int(sw)
        }
        if let wm = workMode {
            obj["workMode"] = Int(wm)
        }
        obj["ts"] = now
        if let data = try? JSONSerialization.data(withJSONObject: obj) {
            do {
                try data.write(to: url, options: .atomic)
                liveStateCoalescer.noteEventWrite(.init(
                    battery: battery.map(Int.init), lightMode: lightMode.map(Int.init),
                    switchState: switchState.map(Int.init),
                    workMode: workMode.map(Int.init),
                    firmwareMain: firmwareMain.map(Int.init), firmwareSub: firmwareSub.map(Int.init), device: device
                ), at: now)
            } catch {
                liveStateCoalescer = LiveStateWriteCoalescer()
            }
        }
    }

    private func writeLegacy(_ data: Data, peripheral: CBPeripheral, characteristic: CBCharacteristic,
                             type: CBCharacteristicWriteType, onAbandon: @escaping () -> Void = {}, onSend: (() -> Void)? = nil) {
        let epoch = connectionGeneration
        legacyCommandDrain.submit(data[2], onAbandon: onAbandon) { [weak self, weak peripheral] token in
            guard let self, let peripheral, self.connectionGeneration == epoch,
                  self.peripheral === peripheral, self.connectionLock.holdsLock, !self.presentationPoisoned else { onAbandon(); return }
            onSend?()
            peripheral.writeValue(data, for: characteristic, type: type)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.connectionGeneration == epoch else { return }
                self.legacyCommandDrain.expired(token)
            }
        }
    }

    private func requestDeviceStatus() {
        guard connectionLock.holdsLock, let commandChar, let peripheral else { return }
        let query = Data(header + [0x00] + trailer)
        let wt: CBCharacteristicWriteType =
            commandChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        writeLegacy(query, peripheral: peripheral, characteristic: commandChar, type: wt)
    }

    private func startStatusPolling() {
        statusPollTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.5)
        timer.setEventHandler { [weak self] in
            guard let self, !self.presentationDraining, !self.presentationSession.isChangingMode, self.statusWaiters.isEmpty, self.approvalWaiters.isEmpty, self.pendingApprovalRead == nil, self.pendingPresentationRead == nil else { return }
            self.requestDeviceStatus()
        }
        statusPollTimer = timer
        timer.resume()
    }

    private func stopStatusPolling() {
        statusPollTimer?.cancel()
        statusPollTimer = nil
    }

    /// 主动查询一次设备状态，等待下一个 notify 回包 (timeout 秒内)。
    /// 超时或断连返回 nil；审批不能使用上一次查询的缓存。完成回调在 main 队列。
    func querySwitchState(timeout: TimeInterval = 1.5,
                          completion: @escaping (AgentDeviceStatus?) -> Void) {
        guard approvalChannelReady, statusWaiters.acceptsResponses, connectionLock.holdsLock, let commandChar, let peripheral else {
            completion(nil)
            return
        }
        // 发设备状态查询命令 AA BB 00 CC DD
        let query = Data(header + [0x00] + trailer)
        let wt: CBCharacteristicWriteType =
            commandChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        writeLegacy(query, peripheral: peripheral, characteristic: commandChar, type: wt, onAbandon: { completion(nil) }) { [weak self] in
            guard let self else { completion(nil); return }
            let requestID = self.statusWaiters.append(completion)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, self.statusWaiters.timeOut(requestID) else { return }
                self.approvalChannelReady = false
                self.central.cancelPeripheralConnection(peripheral)
            }
        }
    }

    private func readApprovalCommand(_ command: UInt8, completion: @escaping (Data?) -> Void) {
        guard approvalChannelReady, pendingApprovalRead == nil, connectionLock.holdsLock,
              let peripheral, let commandChar else { completion(nil); return }
        let id = UUID(), generation = connectionGeneration
        pendingApprovalRead = ApprovalRead(id: id, generation: generation, command: command, completion: completion)
        peripheral.writeValue(Data(header + [command] + trailer), for: commandChar,
                              type: commandChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, let pending = self.pendingApprovalRead,
                  pending.id == id, self.connectionGeneration == generation else { return }
            self.pendingApprovalRead = nil
            self.approvalChannelReady = false
            pending.completion(nil)
            self.central.cancelPeripheralConnection(peripheral)
        }
    }

    private func queryApprovalStatus(reportBinding: Bool = false, completion: @escaping ([String: Any]) -> Void) {
        guard !nativePermissionTerminationInProgress, !presentationSession.isChangingMode, !presentationDraining,
              pendingPresentationRead == nil, !presentationPoisoned,
              reportBinding || ApprovalAutomationControl.isEnabled() else {
            completion(Self.approvalReply(nil, profile: nil, binding: nil, fresh: false, terminating: true))
            return
        }
        approvalWaiters.append(completion)
        guard approvalRequestID == nil else { return }
        let id = UUID(), generation = connectionGeneration
        approvalRequestID = id
        approvalDrainToken = legacyCommandDrain.reserveApproval()
        guard approvalChannelReady, connectionLock.holdsLock else {
            finishApproval(id: id, status: nil, profile: nil, binding: nil); return
        }
        Task { @MainActor in
            let authority = await FirmwareRuntimeCatalog.shared.snapshot()
            guard self.approvalRequestID == id else { return }
            guard generation == self.connectionGeneration, self.approvalChannelReady, self.connectionLock.holdsLock else {
                self.finishApproval(id: id, status: nil, profile: nil, binding: nil); return
            }
            querySwitchState(timeout: 1) { first in
                guard self.approvalRequestID == id else { return }
                guard first != nil, generation == self.connectionGeneration else {
                    self.finishApproval(id: id, status: nil, profile: nil, binding: nil); return
                }
                self.readApprovalCommand(0x9F) { frame in
                    guard self.approvalRequestID == id else { return }
                    guard let frame, generation == self.connectionGeneration else {
                        self.finishApproval(id: id, status: nil, profile: nil, binding: nil); return
                    }
                    let profile = authority.profile(frame, hasValidStatus: first != nil)
                    if profile.mayQuerySideSwitchBindings {
                        self.readApprovalCommand(0x97) { bindingFrame in
                            guard self.approvalRequestID == id else { return }
                            guard generation == self.connectionGeneration, let bindingFrame,
                                  let binding = WS2SettingsReadback.sideSwitch(bindingFrame) else {
                                self.finishApproval(id: id, status: nil, profile: nil, binding: nil); return
                            }
                            self.querySwitchState(timeout: 1) { current in
                                self.finishApproval(id: id, status: generation == self.connectionGeneration ? current : nil, profile: profile, binding: binding)
                            }
                        }
                    } else {
                        self.querySwitchState(timeout: 1) { current in
                            self.finishApproval(id: id, status: generation == self.connectionGeneration ? current : nil, profile: profile, binding: nil)
                        }
                    }
                }
            }
        }
    }

    private func finishApproval(id: UUID, status: AgentDeviceStatus?, profile: FirmwareCapabilityProfile?, binding: SideSwitchReadback?) {
        guard approvalRequestID == id else { return }
        approvalRequestID = nil
        let drainedApproval = approvalDrainToken
        approvalDrainToken = nil
        if let drainedApproval { legacyCommandDrain.complete(drainedApproval) }
        if let state = hookStateDelivery.takePending(), approvalChannelReady { deliverHookState(state) }
        let body = Self.approvalReply(status, profile: profile, binding: binding,
            fresh: status != nil && approvalChannelReady,
            terminating: nativePermissionTerminationInProgress || !ApprovalAutomationControl.isEnabled())
        let kimiState: Int? = nativePermissionTerminationInProgress ? nil :
            (ApprovalBindingPolicy.effectiveSwitchState(body) == 0 ? 0 : (ApprovalBindingPolicy.assignedAction(in: body) == .manual ? 1 : nil))
        KimiConfigLeverSync.synchronizeManaged(switchState: kimiState)
        let waiters = approvalWaiters
        approvalWaiters.removeAll()
        for waiter in waiters { waiter(body) }
    }

    static func approvalReply(_ status: AgentDeviceStatus?, profile: FirmwareCapabilityProfile?, binding: SideSwitchReadback?, fresh: Bool, terminating: Bool = false) -> [String: Any] {
        var body = statusReply(status, cachedSwitch: nil, cachedLight: nil)
        let allowed = !terminating && ApprovalBindingPolicy.mayAutoApprove(physicalState: status?.switchState, fresh: fresh, profile: profile, binding: binding)
        body["physicalSwitchState"] = status.map { $0.switchState } ?? NSNull()
        let action = fresh ? ApprovalBindingPolicy.assignedAction(physicalState: status?.switchState, profile: profile, binding: binding) : nil
        body["leverAction"] = action.map { $0.rawValue as Any } ?? NSNull()
        if action == .shortcut || action == .macro,
           let position = status?.switchState, let binding, binding.positions.indices.contains(position) {
            body["leverActionBytes"] = Array(binding.positions[position].action)
        }
        if allowed { body["switchState"] = 0 }
        else if action == .manual { body["switchState"] = 1 }
        else { body["switchState"] = NSNull() }
        body["approvalAutoVerified"] = allowed
        body["approvalProofComplete"] = fresh && !terminating && action != nil
        return body
    }


    @discardableResult
    func startSocketListener() -> Bool {
        guard AgentInstanceLock.isValidSocketPath(socketPath) else {
            emit("Unix socket 路径过长（上限 \(AgentInstanceLock.maxSocketPathBytes - 1) 字节）: \(socketPath)")
            return false
        }
        switch AgentInstanceLock.acquire(socketPath: socketPath) {
        case .acquired(let fd):
            instanceLockFd = fd
        case .heldByOther:
            emit("已有 Agent 实例持有锁，拒绝接管 Unix socket: \(socketPath)")
            return false
        case .unavailable(let err):
            emit("无法获取 Agent 实例锁（errno \(err)），仅按 socket 探测判断")
        }
        // 兼容未加锁的旧版 Agent 仍在运行的情况
        if Self.hasLiveSocket(at: socketPath) {
            emit("已有 Agent 在监听 Unix socket: \(socketPath)")
            return false
        }

        startWatchdog()
        // 清理没有监听进程的残留 socket
        unlink(socketPath)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { emit("socket() 失败"); return false }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        socketPath.withCString { ptr in
            withUnsafeMutablePointer(to: &addr.sun_path) { sunPath in
                let buf = UnsafeMutableRawPointer(sunPath).assumingMemoryBound(to: CChar.self)
                strcpy(buf, ptr)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else { emit("bind() 失败: \(errno)"); close(fd); return false }

        listen(fd, SOMAXCONN)
        emit("监听 Unix socket: \(socketPath)")
        codexDesktopLever.start()
        kimiDesktopLever.start()

        // accept 线程只负责收连接；读请求放到并发队列并设读超时，
        // 避免一个不发数据的客户端卡死 accept、塞满 backlog。
        let clientQueue = DispatchQueue(label: "labs.aha.ahakeyconfig.agent.client", qos: .utility,
                                        attributes: .concurrent)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while true {
                let clientFd = accept(fd, nil, nil)
                guard clientFd >= 0 else { continue }
                var tv = timeval(tv_sec: 2, tv_usec: 0)
                setsockopt(clientFd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                clientQueue.async { self?.handleClient(clientFd) }
            }
        }
        return true
    }

    // MARK: - 看门狗

    private func startWatchdog() {
        KimiConfigLeverSync.synchronizeManaged(switchState: nil)
        processDetector.start()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 10, repeating: 10)
        timer.setEventHandler { [weak self] in
            self?.checkWatchdog()
        }
        timer.resume()
        watchdogTimer = timer
    }

    private func checkWatchdog() {
        // Defaults require the same fresh binding proof as Hook grants.
        let fresh = commandChar != nil && peripheral != nil
            && lastDeviceStatusAt.map { Date().timeIntervalSince($0) < 5 } == true
        if fresh, KimiConfigLeverSync.hasAhaKeyHooks(at: KimiConfigPolicySync.productionConfigURL) {
            queryApprovalStatus { _ in }
        } else { KimiConfigLeverSync.synchronizeManaged(switchState: nil) }
        guard let lastAt = lastHookStateAt else { return }
        let elapsed = Date().timeIntervalSince(lastAt)
        let threshold = watchdogTimeout(for: lastSentState)
        // 归位门控：只有目标 CLI 进程全部退出（崩溃/退出导致 end 类 hook 永远丢失）
        // 才允许归位；进程仍存活 = 长思考/长执行中无新 hook，必须保持灯效。
        switch HookStateWatchdog.decide(HookStateWatchdog.Input(
            lastSentState: lastSentState,
            elapsedSinceLastHook: elapsed,
            timeout: threshold,
            isTargetProcessRunning: processDetector.isAnyTargetRunning
        )) {
        case .notActiveState, .withinTimeout:
            return
        case .heldProcessAlive:
            if !didLogWatchdogHold {
                didLogWatchdogHold = true
                emit("⏰ 看门狗：\(Int(elapsed))s 无 hook 活动（上次 LED=\(lastSentState)，阈值 \(Int(threshold))s），但目标进程仍在运行，保持灯效")
            }
            return
        case .resetToIdle:
            emit("⏰ 看门狗：\(Int(elapsed))s 无 hook 活动且目标进程已退出（上次 LED=\(lastSentState)，阈值 \(Int(threshold))s），自动发 Stop(5)")
            didLogWatchdogHold = false
            sendState(5)
            lastHookStateAt = nil  // 重置，避免重复触发
        }
    }

    // MARK: - Socket handling

    private static func hasLiveSocket(at path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        path.withCString { ptr in
            withUnsafeMutablePointer(to: &addr.sun_path) { sunPath in
                let buf = UnsafeMutableRawPointer(sunPath).assumingMemoryBound(to: CChar.self)
                strcpy(buf, ptr)
            }
        }

        return withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
    }

    /// 单个客户端的处理：读一包请求，按 JSON 或旧版纯数字分发。
    ///
    /// 协议：
    /// - JSON 一行：`{"cmd":"state","value":3}` / `{"cmd":"permission","value":1}` / `{"cmd":"status"}`
    /// - 纯数字（兼容旧 `ahakey-state.sh`）：`3` → sendState(3)，不回包
    private func handleClient(_ clientFd: Int32) {
        var buf = [UInt8](repeating: 0, count: 1024)
        let n = read(clientFd, &buf, buf.count)
        guard n > 0 else { close(clientFd); return }

        let line = String(bytes: buf[0 ..< Int(n)], encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // JSON 请求
        if let lineData = line.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any],
           let cmd = obj["cmd"] as? String {
            DispatchQueue.main.async { [weak self] in
                self?.handleJsonCommand(cmd: cmd, obj: obj, clientFd: clientFd)
            }
            return // fd 在命令 handler 里最终关闭
        }

        // 旧协议：纯数字当作 state，fire-and-forget
        if let state = UInt8(line) {
            DispatchQueue.main.async { [weak self] in self?.sendState(state) }
        }
        close(clientFd)
    }

    /// 在主队列执行的 JSON 命令分发。回包由 `replyAndClose` 负责异步写入 + 关 fd。
    private func handleJsonCommand(cmd: String, obj: [String: Any], clientFd: Int32) {
        if cmd == "read_rssi" {
            guard connectionLock.holdsLock, let peripheral, peripheral.state == .connected,
                  pendingRSSIRead == nil else {
                Self.replyAndClose(clientFd, [:]); return
            }
            let id = UUID()
            pendingRSSIRead = (id, clientFd)
            peripheral.readRSSI()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, self.pendingRSSIRead?.id == id else { return }
                self.finishRSSIRead(nil)
            }
            return
        }
        codexDesktopLever.observe(obj)
        if cmd == "kimi_desktop_control_changed" {
            kimiDesktopLever.controlChanged()
            Self.replyAndClose(clientFd, kimiDesktopLever.snapshot()); return
        }
        if cmd == "kimi_desktop_status" {
            Self.replyAndClose(clientFd, kimiDesktopLever.snapshot()); return
        }
        if cmd == "codex_desktop_status" {
            Self.replyAndClose(clientFd, codexDesktopLever.snapshot()); return
        }
        let connected = !presentationPoisoned && connectionLock.holdsLock && commandChar != nil && peripheral != nil && cachedSwitchState != nil
        presentationSession.updateConnection(connected: connected, generation: connectionGeneration)
        foregroundReceiver?.revalidate()
        if connected, ["state", "state_with_reset", "permission"].contains(cmd),
           let task = obj["task"] as? [String: String], let metadata = WS3TaskMetadata(dictionary: task),
           let value = obj["value"] as? Int, (0...8).contains(value) {
            presentationSession.observe(metadata, state: UInt8(value))
        }
        switch cmd {
        case "presentation_tasks":
            replyWithPresentationOverview(clientFd)
        case "presentation_foreground":
            let accepted = WS3ForegroundUpdate(parameters: obj).map { receiveForeground($0) } ?? false
            Self.replyAndClose(clientFd, ["ok": accepted])
        case "presentation_mode", "presentation_mode_restore":
            guard connected, approvalChannelReady else {
                Self.replyAndClose(clientFd, ["error": WS3PresentationError.unavailable.rawValue]); return
            }
            guard let mode = Self.parsePresentationMode(obj["mode"]) else {
                Self.replyAndClose(clientFd, ["error": WS3PresentationError.invalidReply.rawValue]); return
            }
            guard WS3PresentationRequestTarget.matches(obj, deviceID: peripheral?.identifier, generation: connectionGeneration) else {
                Self.replyAndClose(clientFd, ["error": WS3PresentationError.connectionChanged.rawValue]); return
            }
            guard approvalRequestID == nil, pendingApprovalRead == nil else {
                Self.replyAndClose(clientFd, ["error": WS3PresentationError.busy.rawValue]); return
            }
            Task { @MainActor [weak self] in
                guard let self else { close(clientFd); return }
                guard WS3PresentationRequestTarget.matches(obj, deviceID: self.peripheral?.identifier, generation: self.connectionGeneration) else {
                    Self.replyAndClose(clientFd, ["error": WS3PresentationError.connectionChanged.rawValue]); return
                }
                guard self.approvalRequestID == nil, self.pendingApprovalRead == nil else {
                    Self.replyAndClose(clientFd, ["error": WS3PresentationError.busy.rawValue]); return
                }
                if cmd == "presentation_mode_restore", self.presentationSession.requestedMode != nil {
                    self.replyWithPresentationOverview(clientFd); return
                }
                if self.presentationSession.requestedMode != mode {
                    self.pendingStateReset?.cancel(); self.pendingStateReset = nil
                    self.lastHookStateAt = nil
                }
                do {
                    _ = try await self.presentationSession.activate(mode, onlyIfUnselected: cmd == "presentation_mode_restore")
                    DistributedNotificationCenter.default().postNotificationName( WS3ForegroundReceiver.refreshNotification, object: nil,
                        userInfo: nil, deliverImmediately: true)
                    self.replyWithPresentationOverview(clientFd)
                } catch {
                    Self.replyAndClose(clientFd, ["error": (error as? WS3PresentationError ?? .connectionChanged).rawValue])
                }
            }
        case "state":
            if let v = obj["value"] as? Int {
                lastHookStateAt = Date()
            didLogWatchdogHold = false
                sendState(UInt8(clamping: v))
            }
            Self.replyAndClose(clientFd, ["ok": true])

        case "state_with_reset":
            let stateValue = obj["value"] as? Int ?? 0
            let resetValue = obj["resetValue"] as? Int ?? 4
            let delayMs = max(0, obj["delayMs"] as? Int ?? 1200)
            sendState(UInt8(clamping: stateValue))
            scheduleStateReset(
                to: UInt8(clamping: resetValue),
                afterMs: delayMs,
                reason: "temporary state \(stateValue) -> reset \(resetValue)"
            )
            Self.replyAndClose(clientFd, ["ok": true])

        case "permission":
            // 发 PermissionRequest 对应的 state（默认 1），同时主动查询拨杆
            let stateValue = obj["value"] as? Int ?? 1
            lastHookStateAt = Date()
            didLogWatchdogHold = false
            sendState(UInt8(clamping: stateValue))
            queryApprovalStatus { body in
                self.emit("← permission 回包 switchState=\(String(describing: body["switchState"]))")
                if let s = body["switchState"] as? Int, s != 0 {
                    self.emit("（自动批准条件未验证：PermissionRequest 交回原生确认）")
                } else if body["switchState"] is NSNull {
                    self.emit("（switchState 缺省：批准链可能仍交回手动；请把「蓝牙」交给 Agent 并连上键盘。）")
                }
                Self.replyAndClose(clientFd, body)
            }

        case "status":
            if presentationPoisoned {
                Self.replyAndClose(clientFd, Self.statusReply(nil, cachedSwitch: nil, cachedLight: nil)); return
            }
            // 只有实体键盘通过 BLE 上报过拨杆状态，才视为已连接。
            if cachedSwitchState != nil {
                Self.replyAndClose(clientFd, [
                    "approvalPolicyVersion": 1, "approvalAutoVerified": false,
                    "switchState": cachedSwitchState.map { Int($0) } ?? NSNull(),
                    "lightMode": cachedLightMode.map { Int($0) } ?? NSNull(),
                ])
            } else {
                querySwitchState(timeout: 1.5) { status in
                    Self.replyAndClose(clientFd, Self.statusReply(status, cachedSwitch: self.cachedSwitchState,
                                                                 cachedLight: self.cachedLightMode))
                }
            }

        case "kimi_approval_status":
            guard ApprovalAutomationControl.isEnabled(.kimi) else {
                Self.replyAndClose(clientFd, ["ahakeyManaged": false]); return
            }
            queryApprovalStatus { body in Self.replyAndClose(clientFd, body) }

        case "approval_status":
            queryApprovalStatus { body in Self.replyAndClose(clientFd, body) }

        case "lever_status":
            queryApprovalStatus(reportBinding: true) { body in Self.replyAndClose(clientFd, body) }

        default:
            Self.replyAndClose(clientFd, ["error": "unknown cmd: \(cmd)"])
        }
    }

    /// Only a response to the current BLE query can authorize a tool. Display caches
    /// deliberately do not participate in this reply, including on timeout/disconnect.
    static func permissionReply(_ status: AgentDeviceStatus?) -> [String: Any] {
        let physicalSwitch = status.flatMap { (0...1).contains($0.switchState) ? $0.switchState : nil }
        return [
            "approvalPolicyVersion": 1,
            "physicalSwitchState": physicalSwitch.map { $0 as Any } ?? NSNull(),
            "approvalAutoVerified": physicalSwitch == 0,
            "switchState": physicalSwitch.map { $0 as Any } ?? NSNull(),
            "lightMode": status.map { $0.lightMode as Any } ?? NSNull(),
        ]
    }

    static func statusReply(_ status: AgentDeviceStatus?,
                            cachedSwitch: UInt8?,
                            cachedLight: UInt8?) -> [String: Any] {
        if let s = status {
            return ["switchState": s.switchState, "lightMode": s.lightMode, "approvalPolicyVersion": 1, "approvalAutoVerified": false]
        }
        return [
            "approvalPolicyVersion": 1, "approvalAutoVerified": false,
            "switchState": cachedSwitch.map { Int($0) } ?? NSNull(),
            "lightMode": cachedLight.map { Int($0) } ?? NSNull(),
        ]
    }

    private func scheduleStateReset(to state: UInt8, afterMs: Int, reason: String) {
        pendingStateReset?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.sendState(state)
            self.emit("自动回落灯态：\(reason)")
        }
        pendingStateReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(afterMs), execute: work)
    }

    private static func replyAndClose(_ fd: Int32, _ dict: [String: Any]) {
        DispatchQueue.global(qos: .utility).async {
            var noSigPipe: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: []) {
                var out = data
                out.append(0x0A) // \n 作为消息边界
                _ = out.withUnsafeBytes { ptr -> Int in
                    guard let base = ptr.baseAddress else { return -1 }
                    return Darwin.write(fd, base, ptr.count)
                }
            }
            close(fd)
        }
    }

    // MARK: - Confirmed runtime presentation (main queue)

    static func parsePresentationMode(_ value: Any?) -> WS3PresentationMode? {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return nil }
        return try? JSONDecoder().decode(WS3PresentationMode.self, from: data)
    }

    private func replyWithPresentationOverview(_ fd: Int32) {
        if let data = try? JSONEncoder().encode(presentationSession.overview().supportingTargetedModeWrites()),
           let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            Self.replyAndClose(fd, body)
        } else { Self.replyAndClose(fd, ["error": WS3PresentationError.invalidReply.rawValue]) }
    }

    @MainActor
    func prepareForTermination() async {
        nativePermissionTerminationInProgress = true
        hookStateDelivery.reset()
        if let id = approvalRequestID { finishApproval(id: id, status: nil, profile: nil, binding: nil) }
        KimiConfigLeverSync.synchronizeManaged(switchState: nil)
        async let codexRecovery: Void = codexDesktopLever.shutdown()
        async let kimiRecovery: Void = kimiDesktopLever.shutdown()
        _ = await (codexRecovery, kimiRecovery)
        await presentationSession.quiesce()
    }

    @MainActor
    private func exchangePresentation(_ request: Data) async throws -> Data {
        guard !presentationDraining else {
            throw WS3PresentationError.busy
        }
        let epochBeforeDrain = connectionGeneration
        let drainID = UUID()
        presentationDrainID = drainID
        do { try await legacyCommandDrain.waitUntilIdle() }
        catch {
            if presentationDrainID == drainID { presentationDrainID = nil }
            if epochBeforeDrain == connectionGeneration, !(error is CancellationError) { poisonPresentationConnection() }
            throw error
        }
        if presentationDrainID == drainID { presentationDrainID = nil }
        try Task.checkCancellation()
        guard epochBeforeDrain == connectionGeneration else { throw WS3PresentationError.connectionChanged }
        return try await withCheckedThrowingContinuation { continuation in
            guard !presentationPoisoned, pendingPresentationRead == nil, connectionLock.holdsLock,
                  let peripheral, let commandChar else {
                continuation.resume(throwing: WS3PresentationError.unavailable); return
            }
            let id = UUID(), epoch = connectionGeneration
            pendingPresentationRead = PresentationRead(id: id, generation: epoch, request: request) {
                continuation.resume(with: $0)
            }
            presentationReplyBytes = 0; presentationReplyCommands = []
            peripheral.writeValue(request, for: commandChar,
                type: commandChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.connectionGeneration == epoch, self.pendingPresentationRead?.id == id else { return }
                // One bounded failure diagnostic, not a per-notification trace.
                // Requests here contain only catalog/display selectors or states.
                let commands = self.presentationReplyCommands.sorted().map { String(format: "%02X", $0) }.joined(separator: ",")
                let arguments = request.dropFirst(3).dropLast(2).map { String(format: "%02X", $0) }.joined(separator: " ")
                let message = "[ahakey-display] request timeout opcode=\(String(format: "%02X", request[2])) args=\(arguments) bytes=\(self.presentationReplyBytes) seen=\(commands)\n"
                FileHandle.standardError.write(Data(message.utf8))
                self.poisonPresentationConnection()
            }
        }
    }

    private func sendPresentationDefault() -> Bool {
        guard !presentationPoisoned, connectionLock.holdsLock, let peripheral, let commandChar else { return false }
        writeLegacy(WS3PresentationCommand.single(state: 8).request!, peripheral: peripheral, characteristic: commandChar,
            type: commandChar.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse)
        Self.writeLiveState(stateValue: 8)
        return true
    }

    /// ACKs carry no transaction ID. After timeout/sleep, never reuse this
    /// channel; late ACKs cannot authorize a new mode or snapshot.
    private func poisonPresentationConnection() {
        presentationPoisoned = true
        hookStateDelivery.reset()
        approvalChannelReady = false
        presentationSession.updateConnection(connected: false, generation: connectionGeneration)
        foregroundReceiver?.revalidate()
        pendingStateReset?.cancel(); pendingStateReset = nil
        let pending = pendingPresentationRead
        pendingPresentationRead = nil
        pending?.completion(.failure(WS3PresentationError.timedOut))
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
    }

    // MARK: - Connection

    /// 跨进程 BLE 连接锁（阶段 3，flock）：发起连接前必须持有；抢不到绝对不 attach（含系统已连接外设）
    private let connectionLock = BLEConnectionLock()
    /// 锁被 GUI 占用的提示是否已记录（只记一次状态转换，重试不刷日志）
    private var didLogLockBusy = false
    /// 抢锁失败后的 15s 重试项
    private var lockRetryItem: DispatchWorkItem?
    private var pairingRecoveryCheck: DispatchWorkItem?

    private func invalidateBLEConnection() {
        finishRSSIRead(nil)
        resetFirmwareIdentity()
        lastDeviceStatusAt = nil
        KimiConfigLeverSync.synchronizeManaged(switchState: nil)
        presentationDrainID = nil
        hookStateDelivery.reset()
        legacyCommandDrain.reset()
        presentationSession.updateConnection(connected: false, generation: connectionGeneration)
        foregroundReceiver?.revalidate()
        let presentationRead = pendingPresentationRead
        pendingPresentationRead = nil
        presentationRead?.completion(.failure(WS3PresentationError.connectionChanged))
        approvalChannelReady = false
        connectionGeneration &+= 1
        stopStatusPolling()
        let pendingRead = pendingApprovalRead
        pendingApprovalRead = nil
        if let id = approvalRequestID { finishApproval(id: id, status: nil, profile: nil, binding: nil) }
        pendingRead?.completion(nil)
        Self.liveStateCoalescer = LiveStateWriteCoalescer()
        commandChar = nil
        notifyChar = nil
        commandNotificationFramer.reset()
        notifyNotificationFramer.reset()
        self.peripheral = nil
        cachedSwitchState = nil
        codexDesktopLever.status(physical: nil, generation: connectionGeneration)
        kimiDesktopLever.status(physical: nil, generation: connectionGeneration)
        cachedLightMode = nil
        lastLoggedStatus = nil
        pendingStateReset?.cancel()
        pendingStateReset = nil
        // 把 pending 的 waiter 全部通知为 nil（避免 hook 客户端一直等）
        statusWaiters.resolveAll(with: nil)
        connectionSessionID = nil
    }

    private func systemConnectedAhaKeyPeripheral() -> CBPeripheral? {
        let candidates = central.retrieveConnectedPeripherals(
            withServices: [serviceUUID, deviceInfoServiceUUID, hidServiceUUID, batteryServiceUUID]
        ).filter { matchesDeviceName($0.name) }
        guard let id = BLEConnectionAttemptGuard.preferredConnectedID(
            among: candidates.map(\.identifier), previous: lastUUID
        ) else { return nil }
        return candidates.first { $0.identifier == id }
    }

    /// 键盘休眠后由 macOS HID 自动重连时会停止 BLE 广播，单纯 scanForPeripherals 永远扫不到；
    /// 扫描期间低频轮询系统已连接外设，发现 AhaKey 后立刻停止扫描并建立配置链路。
    private func startConnectedPeripheralPolling() {
        stopConnectedPeripheralPolling()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 3.0, repeating: 3.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.central.state == .poweredOn,
                  self.peripheral == nil,
                  self.connectionAttempt.mayBegin,
                  self.connectionLock.holdsLock else {
                self.stopConnectedPeripheralPolling()
                return
            }
            guard let p = self.systemConnectedAhaKeyPeripheral() else {
                self.pairingDirectory.observeConnectedDevices()
                return
            }
            self.central.stopScan()
            self.stopConnectedPeripheralPolling()
            self.emit("系统已连接: \(p.name ?? "?")")
            self.beginPeripheralConnection(p, systemConnected: true)
        }
        connectedPeripheralPollTimer = timer
        timer.resume()
    }

    private func stopConnectedPeripheralPolling() {
        connectedPeripheralPollTimer?.cancel()
        connectedPeripheralPollTimer = nil
    }

    private func connectAutomatically() {
        guard central.state == .poweredOn else { return }
        defer { schedulePairingRecoveryCheck() }
        let connected = systemConnectedAhaKeyPeripheral()
        if connectionAttempt.requiresManualRetry {
            if let connected,
               pairingDirectory.allowsAutomaticConnection(to: connected.identifier, systemConnected: true) {
                connectionAttempt.resumeAfterVerifiedConnection()
            } else if connected == nil, let lastUUID, pairingDirectory.status(for: lastUUID) == .paired {
                connectionAttempt.resumeAfterVerifiedConnection()
            } else {
                if connected == nil { pairingDirectory.observeConnectedDevices() }
                return
            }
        }
        guard connectionAttempt.mayBegin else { return }
        if connected == nil, let lastUUID {
            switch pairingDirectory.status(for: lastUUID) {
            case .forgotten:
                pairingDirectory.pause(lastUUID)
                connectionAttempt.pauseForPairing()
            case .manualRequired:
                connectionAttempt.pauseForPairing()
            case .paired, .unknown:
                break
            }
            guard connectionAttempt.mayBegin else {
                central.stopScan()
                stopConnectedPeripheralPolling()
                return
            }
        }
        guard acquireConnectionLock() else { return }
        // Prefer the only live HID/config device to a cached, disconnected UUID.
        if let p = connected {
            stopConnectedPeripheralPolling()
            emit("系统已连接: \(p.name ?? "?")")
            beginPeripheralConnection(p, systemConnected: true)
            return
        }

        pairingDirectory.observeConnectedDevices()
        if let uuid = lastUUID, uuid != timedOutKnownUUID,
           let p = central.retrievePeripherals(withIdentifiers: [uuid]).first {
            stopConnectedPeripheralPolling()
            emit("直连已知设备: \(uuid.uuidString.prefix(8))…")
            beginPeripheralConnection(p)
            return
        }

        // 3. 扫描（同时每 3 秒复查系统已连接 HID 设备，避免键盘唤醒直连系统后永久卡死在扫描态）
        emit("开始扫描…")
        // Freshly paired WS3 keyboards may advertise only HID/Battery. Keep the
        // name whitelist in didDiscover; discovering is never approval evidence.
        central.scanForPeripherals(withServices: [serviceUUID, hidServiceUUID, batteryServiceUUID], options: nil)
        startConnectedPeripheralPolling()
    }

    private func beginPeripheralConnection(_ target: CBPeripheral, systemConnected: Bool = false) {
        guard connectionLock.holdsLock else { return }
        guard pairingDirectory.allowsAutomaticConnection(to: target.identifier, systemConnected: systemConnected) else {
            if pairingDirectory.status(for: target.identifier) == .manualRequired {
                connectionAttempt.pauseForPairing()
                central.stopScan()
                stopConnectedPeripheralPolling()
                schedulePairingRecoveryCheck()
            } else {
                startConnectedPeripheralPolling()
            }
            return
        }
        stopConnectedPeripheralPolling()
        guard let ticket = connectionAttempt.begin(target: target.identifier,
                  retryAutomatically: true) else { return }
        if systemConnected { pairingDirectory.recordAutomaticRecoveryAttempt(for: target.identifier) }
        peripheral = target
        target.delegate = self
        central.connect(target, options: nil)
        connectionDeadline?.cancel()
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.peripheral === target, self.connectionAttempt.timeOut(ticket) else { return }
            self.central.stopScan()
            self.approvalChannelReady = false
            if target.identifier == self.lastUUID { self.timedOutKnownUUID = target.identifier }
            self.emit(NSLocalizedString("连接等待超时", comment: ""))
            if self.connectionAttempt.requiresManualRetry {
                self.emit(NSLocalizedString("新设备连接等待超时，已取消待连接请求并暂停自动重试；请先在 macOS 蓝牙中完成配对，再点击连接设备。", comment: ""))
            }
            self.central.cancelPeripheralConnection(target)
        }
        connectionDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + BLEConnectionAttemptGuard.deadlineSeconds, execute: deadline)
    }

    /// 发起连接前必须持有跨进程连接锁；被 GUI 持有时不 attach，15s 后重试（不刷日志）。
    private func acquireConnectionLock() -> Bool {
        guard !connectionLock.holdsLock else { return true }
        if connectionLock.acquire() {
            if didLogLockBusy {
                emit(NSLocalizedString("GUI 已释放蓝牙，恢复连接", comment: ""))
                didLogLockBusy = false
            }
            return true
        }
        if !didLogLockBusy {
            emit(NSLocalizedString("蓝牙被 GUI 占用，等待释放后重试", comment: ""))
            didLogLockBusy = true
        }
        scheduleLockRetry()
        return false
    }

    /// 抢锁失败后的 15s 低频重试；抢到锁后继续走正常连接流程。
    private func scheduleLockRetry() {
        guard lockRetryItem == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lockRetryItem = nil
            guard !self.connectionLock.holdsLock, self.peripheral == nil else { return }
            self.connectAutomatically()
        }
        lockRetryItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: item)
    }

    /// While paused, only look for renewed pairing evidence. Do not scan or attach to the stale UUID.
    private func schedulePairingRecoveryCheck() {
        guard connectionAttempt.requiresManualRetry, central.state == .poweredOn,
              peripheral == nil, pairingRecoveryCheck == nil else { return }
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pairingRecoveryCheck = nil
            guard self.connectionAttempt.requiresManualRetry, self.peripheral == nil else { return }
            self.connectAutomatically()
        }
        pairingRecoveryCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: check)
    }

    private func emit(_ msg: String) {
        log.info("\(msg)")
        onLog?(msg)
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            timedOutKnownUUID = nil
            emit(NSLocalizedString("蓝牙就绪", comment: ""))
            connectAutomatically()
        } else if central.state == .poweredOff {
            pairingRecoveryCheck?.cancel()
            pairingRecoveryCheck = nil
            stopConnectedPeripheralPolling()
            connectionDeadline?.cancel()
            connectionDeadline = nil
            connectionAttempt.reset()
            invalidateBLEConnection()
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? ""
        guard matchesDeviceName(name), connectionAttempt.mayBegin, connectionLock.holdsLock else { return }
        central.stopScan()
        emit("发现: \(name)")
        beginPeripheralConnection(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard connectionLock.holdsLock, self.peripheral === peripheral,
              connectionAttempt.connected(target: peripheral.identifier) else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        pairingDirectory.observeConnectedTarget(peripheral.identifier)
        connectionDeadline?.cancel()
        connectionDeadline = nil
        connectionGeneration &+= 1
        connectionSessionID = UUID()
        resetFirmwareIdentity()
        approvalChannelReady = true
        presentationPoisoned = false
        hookStateDelivery.reset()
        legacyCommandDrain.reset()
        presentationSession.updateConnection(connected: false, generation: connectionGeneration)
        foregroundReceiver?.revalidate()
        statusWaiters = AgentStatusQueries()
        lastUUID = peripheral.identifier
        timedOutKnownUUID = nil
        emit("已连接: \(peripheral.name ?? "?")")
        peripheral.discoverServices([serviceUUID])
    }

    @discardableResult
    private func pauseForPairingFailure(_ target: CBPeripheral, error: Error?) -> Bool {
        guard BLEPairingFailure.isPairingLoss(error) else { return false }
        pairingDirectory.pause(target.identifier)
        pairingDirectory.recordAutomaticRecoveryAttempt(for: target.identifier)
        connectionAttempt.pauseForPairing()
        connectionDeadline?.cancel()
        connectionDeadline = nil
        lockRetryItem?.cancel()
        lockRetryItem = nil
        pendingStateReset?.cancel()
        pendingStateReset = nil
        central.stopScan()
        stopConnectedPeripheralPolling()
        central.cancelPeripheralConnection(target)
        emit(NSLocalizedString("配对信息已失效，已取消连接并暂停自动重试；请手动重新配对。", comment: ""))
        return true
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        connectionDeadline?.cancel()
        connectionDeadline = nil
        pauseForPairingFailure(peripheral, error: error)
        connectionAttempt.ended(target: peripheral.identifier)
        invalidateBLEConnection()
        guard !connectionAttempt.requiresManualRetry else {
            emit(NSLocalizedString("等待系统配对", comment: ""))
            schedulePairingRecoveryCheck()
            return
        }
        emit("已断开，2s 后重连")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.connectAutomatically()
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        connectionDeadline?.cancel()
        connectionDeadline = nil
        pauseForPairingFailure(peripheral, error: error)
        connectionAttempt.ended(target: peripheral.identifier)
        invalidateBLEConnection()
        emit("连接失败: \(error?.localizedDescription ?? "未知")")
        guard !connectionAttempt.requiresManualRetry else {
            schedulePairingRecoveryCheck()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.connectAutomatically() }
    }

    // MARK: - CBPeripheralDelegate

    private func finishRSSIRead(_ value: Int?) {
        guard let read = pendingRSSIRead else { return }
        pendingRSSIRead = nil
        Self.replyAndClose(read.fd, value.map { ["rssi": $0] } ?? [:])
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard connectionLock.holdsLock, self.peripheral === peripheral, peripheral.state == .connected else { return }
        let value = RSSI.intValue
        finishRSSIRead(error == nil && (-127 ... -1).contains(value) ? value : nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard connectionLock.holdsLock, self.peripheral === peripheral else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else { return }
        peripheral.discoverCharacteristics([commandCharUUID, notifyCharUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard connectionLock.holdsLock, self.peripheral === peripheral else { return }
        for char in service.characteristics ?? [] {
            if char.uuid == commandCharUUID {
                commandChar = char
                emit(NSLocalizedString("命令通道就绪", comment: ""))
            } else if char.uuid == notifyCharUUID {
                notifyChar = char
                peripheral.setNotifyValue(true, for: char)
                emit(NSLocalizedString("通知通道已订阅", comment: ""))
            }
        }
        // Polling keeps GPIO state fresh even on firmware that omits unsolicited updates.
        if commandChar != nil, notifyChar != nil {
            requestDeviceStatus()
            startStatusPolling()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard connectionLock.holdsLock, self.peripheral === peripheral else { return }
        guard characteristic.uuid == commandCharUUID || characteristic.uuid == notifyCharUUID,
              let data = characteristic.value else { return }
        let frames = characteristic.uuid == commandCharUUID
            ? commandNotificationFramer.append(data)
            : notifyNotificationFramer.append(data)
        if pendingPresentationRead != nil { presentationReplyBytes += data.count }
        for frame in frames {
            if pendingPresentationRead != nil, frame.count >= 3 { presentationReplyCommands.insert(frame[2]) }
            if let pending = pendingPresentationRead, pending.generation == connectionGeneration,
               DeviceResponseMatcher.matches(request: pending.request, expectedCommand: pending.request[2], response: frame) {
                if pending.request[2] == 0x9F { recordFirmwareIdentity(frame) }
                pendingPresentationRead = nil
                pending.completion(.success(frame))
            }
            if let pending = pendingApprovalRead, pending.generation == connectionGeneration,
               DeviceResponseMatcher.matches(request: Data(header + [pending.command] + trailer), expectedCommand: pending.command, response: frame) {
                if pending.command == 0x9F { recordFirmwareIdentity(frame) }
                pendingApprovalRead = nil
                pending.completion(frame)
            }
            if let status = Self.parseDeviceStatus(frame) { handleDeviceStatus(status) }
            legacyCommandDrain.received(frame)
        }
    }

    private func recordFirmwareIdentity(_ frame: Data) {
        let key = FirmwareIdentityDisplay.catalogKey(from: frame)
        guard key != displayedFirmwareCatalogKey else { return }
        displayedFirmwareCatalogKey = key
        Self.writeLiveState(firmwareCatalogKey: key, resetFirmwareCatalogKey: key == nil)
    }

    private func resetFirmwareIdentity() {
        displayedFirmwareCatalogKey = nil
        Self.writeLiveState(resetDevice: true)
    }

    private func handleDeviceStatus(_ status: AgentDeviceStatus) {
        if let peripheral { pairingDirectory.markVerified(peripheral.identifier) }
        if let connectionSessionID, let peripheral {
            _ = LastConfirmedDeviceStore.record(ConfirmedDeviceSnapshot(
                sessionID: connectionSessionID, deviceUUID: peripheral.identifier, deviceName: peripheral.name,
                battery: status.battery, switchState: status.switchState,
                workMode: status.workMode, lightMode: status.lightMode,
                confirmedAt: Date().timeIntervalSince1970
            ))
        }
        let leverChanged = cachedSwitchState != UInt8(clamping: status.switchState)
        if let previous = lastLoggedStatus, previous.workMode != status.workMode {
            presentationSession.keyboardWorkModeChanged()
            foregroundReceiver?.revalidate()
            DistributedNotificationCenter.default().postNotificationName(WS3ForegroundReceiver.refreshNotification,
                object: nil, userInfo: nil, deliverImmediately: true)
        }
        cachedSwitchState = UInt8(clamping: status.switchState)
        codexDesktopLever.status(physical: status.switchState, generation: connectionGeneration)
        kimiDesktopLever.status(physical: status.switchState, generation: connectionGeneration)
        presentationSession.updateConnection(connected: !presentationPoisoned, generation: connectionGeneration)
        foregroundReceiver?.revalidate()
        cachedLightMode = UInt8(clamping: status.lightMode)
        lastDeviceStatusAt = Date()
        if leverChanged, KimiConfigLeverSync.hasAhaKeyHooks(at: KimiConfigPolicySync.productionConfigURL) {
            queryApprovalStatus { _ in }
        }
        if lastLoggedStatus != status {
            lastLoggedStatus = status
            emit("← status battery=\(status.battery) light=\(status.lightMode) switch=\(status.switchState)")
        }
        // 只发布实体拨杆状态，并避免相同状态重复写文件。
        let device = peripheral.map { ConnectedKeyboardIdentity(uuid: $0.identifier, name: $0.name) }
        let snapshot = LiveStateWriteCoalescer.Snapshot(
            battery: status.battery, lightMode: status.lightMode, switchState: status.switchState,
            workMode: max(0, status.workMode), firmwareMain: status.firmwareMain, firmwareSub: status.firmwareSub, device: device
        )
        switch Self.liveStateCoalescer.decision(for: snapshot, at: Date().timeIntervalSince1970) {
        case .write:
            Self.writeLiveState(
                battery: UInt8(clamping: status.battery),
                lightMode: UInt8(clamping: status.lightMode), switchState: cachedSwitchState,
                workMode: UInt8(clamping: max(0, status.workMode)),
                firmwareMain: UInt8(clamping: status.firmwareMain), firmwareSub: UInt8(clamping: status.firmwareSub),
                device: device
            )
        case .touchOnly:
            let url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/AhaKeyConfig/current-ide-state.json")
            do {
                try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
            } catch {
                Self.liveStateCoalescer = LiveStateWriteCoalescer()
            }
        case .skip:
            break
        }

        statusWaiters.resolveAll(with: status)
    }

    // MARK: - 协议内联解析

    /// 解析 AA BB 00 [battery][signal][fw_main][fw_sub][work][light][switch][reserve] CC DD
    /// 与 Sources/BLE/AhaKeyProtocol.swift:parseDeviceStatus 等价
    static func parseDeviceStatus(_ data: Data) -> AgentDeviceStatus? {
        guard data.count >= 12,
              data[0] == 0xAA, data[1] == 0xBB,
              data[data.count - 2] == 0xCC, data[data.count - 1] == 0xDD else {
            return nil
        }
        let payload = data[2 ..< data.count - 2]
        guard payload.count >= 8, payload[payload.startIndex] == 0x00 else { return nil }
        let base = payload.startIndex + 1 // 跳过 cmd echo
        return AgentDeviceStatus(
            battery: Int(payload[base]),
            signal: Int(Int8(bitPattern: payload[base + 1])),
            firmwareMain: Int(payload[base + 2]),
            firmwareSub: Int(payload[base + 3]),
            workMode: Int(payload[base + 4]),
            lightMode: Int(payload[base + 5]),
            switchState: Int(payload[base + 6])
        )
    }
}
