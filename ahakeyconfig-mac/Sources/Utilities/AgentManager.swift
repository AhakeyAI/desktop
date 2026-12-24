import AhaKeyConfigShared
import CoreBluetooth
import Foundation
import os.log

private let log = Logger(subsystem: "labs.aha.ahakeyconfig", category: "AgentManager")

// MARK: - 蓝牙占用方（AhaKey Studio 与 Agent 是两套独立进程，同一时刻只应有一个 GATT 连接键盘）

/// 由谁持有与键盘的 BLE 连接。
/// - `ahaKeyStudio`：主 App 连接，用于改键、LCD、本机 LED 测试等。
/// - `agentDaemon`：仅运行 `ahakeyconfig-agent`（Hook → Unix socket → 写 0x90 状态、读拨杆），由 LaunchAgent 拉起。
enum BluetoothConnectionOwner: String, CaseIterable, Identifiable {
    case ahaKeyStudio
    case agentDaemon

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ahaKeyStudio: return "AhaKey Studio"
        case .agentDaemon: return "ahakeyconfig-agent"
        }
    }

    var shortDetail: String {
        switch self {
        case .ahaKeyStudio: return NSLocalizedString("本 App 连接蓝牙，用于配置与同步。Agent 的 LaunchJob 在持有方为 App 时不会加载，避免抢连接。", comment: "")
        case .agentDaemon: return NSLocalizedString("仅 Agent 连接蓝牙。Claude/Cursor/Codex/Kimi Code CLI Hook 才能驱动灯条与拨杆查询；本 App 里无法对键盘发 BLE 命令。", comment: "")
        }
    }
}

enum AgentBluetoothLaunchPolicy {
    static func shouldStartAutomatically(owner: BluetoothConnectionOwner,
                                         applicationGranted: Bool,
                                         agentAuthorization: CBManagerAuthorization) -> Bool {
        guard applicationGranted else { return false }
        return owner != .agentDaemon || agentAuthorization == .allowedAlways
    }
}

/// 管理 ahakeyconfig-agent 守护进程的安装、启停、状态查询
@MainActor
final class AgentManager: ObservableObject {
    static let shared = AgentManager()

    private static let bluetoothOwnerKey = "labs.aha.ahakeyconfig.bluetoothConnectionOwner"
    private static var didApplyLaunchBluetoothPreference = false

    @Published private(set) var isInstalled = false
    @Published private(set) var isRunning = false
    @Published private(set) var isAgentBLEConnected = false   // agent 的 BLE 是否真正连上键盘
    @Published private var configuredHooks = Set<StudioHookClient>()
    var hooksInstalled: Bool { !configuredHooks.isEmpty }
    var claudeHooksInstalled: Bool { hasHookConfiguration(.claude) }
    var cursorHooksInstalled: Bool { hasHookConfiguration(.cursor) }
    var codexHooksInstalled: Bool { hasHookConfiguration(.codex) }
    var kimiHooksInstalled: Bool { hasHookConfiguration(.kimi) }
    @Published private(set) var codexHookInstallationStatus: CodexHookInstallation.Status?
    private var hookRevision: UInt64 = 0
    @Published private(set) var hookOperationLog = ""
    struct HookVerification: Equatable {
        let configurationChecked: Bool
        let entryChecked: Bool
        let eventReceived: Bool
        let hosts: Set<HookExecutionHost>
    }

    /// 用户选择的蓝牙占用方（存 UserDefaults，启动时应用一次）
    @Published var bluetoothConnectionOwner: BluetoothConnectionOwner = .agentDaemon

    /// 安装 / 启停 Agent、写 Hooks 等操作的结果说明；关闭弹窗后由 UI 置 `nil`。
    @Published var agentUserAlert: String?

    /// 正在执行安装或 launchctl 启停，用于界面显示进度，避免「点了没反应」。
    @Published private(set) var manualOperationInProgress = false
    @Published private var activeHandoff: UInt64?
    var isAgentOperationInProgress: Bool { manualOperationInProgress || activeHandoff != nil }
    @Published private(set) var preparingHooks = false
    private var didPrepareHooks = false
    private let handoffQueue = AgentHandoffQueue()
    private(set) var studioHandoffPending = false
    private var inspectorConnectRequested = false
    @Published private(set) var agentIsSystemDisabled = false

    private weak var agentFallbackBLEManager: AhaKeyBLEManager?

    private let label = "labs.aha.ahakeyconfig.agent"
    nonisolated private var hookInstallation: CodexHookInstallation { CodexHookInstallation() }
    private let socketPath: String
    private var ownershipTransitionGeneration: UInt64 = 0
    var bluetoothOwnershipRevision: UInt64 { ownershipTransitionGeneration }
    private let connectionQuery: @Sendable (String) -> Bool
    private var connectionHeartbeatTimer: Timer?
    private var connectionQueryID: UUID?
    private var revocationFeedbackTask: Task<Void, Never>?
    private var connectionPublicationGeneration: UInt64 = 0

    private var launchAgentsDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    private var plistPath: String {
        launchAgentsDirectoryURL.appendingPathComponent("\(label).plist").path
    }

    /// `~/Library/LaunchAgents` 在全新系统用户下可能尚不存在，必须先创建再写 plist，否则会报「folder doesn't exist」类错误。
    private func ensureLaunchAgentsDirectory() throws {
        try FileManager.default.createDirectory(at: launchAgentsDirectoryURL, withIntermediateDirectories: true, attributes: nil)
    }

    private var agentBinaryPath: String {
        // 发版优先使用 app bundle 内部的 agent。`swift run AhaKeyConfig` 是裸可执行文件，
        // 开发时回退到同一 SwiftPM build 目录里的 sibling agent，便于从源码安装 LaunchAgent。
        let bundled = "\(Bundle.main.bundlePath)/Contents/MacOS/ahakeyconfig-agent"
        if FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        if Bundle.main.bundleURL.pathExtension != "app",
           let executableDirectory = Bundle.main.executableURL?.deletingLastPathComponent() {
            let development = executableDirectory.appendingPathComponent("ahakeyconfig-agent").path
            if FileManager.default.isExecutableFile(atPath: development) {
                return development
            }
        }
        return bundled
    }

    nonisolated private static func currentAgentBluetoothAuthorization(at agentBinaryPath: String) -> CBManagerAuthorization {
        guard FileManager.default.isExecutableFile(atPath: agentBinaryPath) else { return .notDetermined }
        let process = Process(), output = Pipe(), finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: agentBinaryPath)
        process.arguments = ["--bluetooth-authorization"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return .notDetermined }
        guard finished.wait(timeout: .now() + 1) == .success else {
            process.terminate()
            return .notDetermined
        }
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rawValue = Int(text), let status = CBManagerAuthorization(rawValue: rawValue) else { return .notDetermined }
        return status
    }

    /// 供界面判断：包内是否带有 agent 可执行文件（发版缺拷贝时 LaunchAgent 无法真正运行）。
    var isAgentBinaryPresentInBundle: Bool {
        FileManager.default.isExecutableFile(atPath: agentBinaryPath)
    }

    /// 兼容性：老版本通过 shell 脚本转发；现在直接调用 agent 二进制。保留路径用于卸载时清理。
    private var legacyHookScriptPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".claude/hooks/ahakey-state.sh").path
    }

    nonisolated private var claudeSettingsPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".claude/settings.json").path
    }

    nonisolated private var cursorHooksPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".cursor/hooks.json").path
    }

    nonisolated private var codexConfigPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/config.toml").path
    }

    nonisolated private var workBuddySettingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".workbuddy/settings.json")
    }

    /// Kimi Code CLI 2.x 读 `~/.kimi-code/config.toml`；仅纯旧版 kimi-cli 回落 `~/.kimi/config.toml`。
    nonisolated private var kimiConfigPath: String {
        KimiConfigPolicySync.productionConfigURL.path
    }
    private var kimiConfigDisplayPath: String { (kimiConfigPath as NSString).abbreviatingWithTildeInPath }
    private var kimiCliFallbackRoot: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/uv/tools/kimi-cli").path
    }

    private var localBinDirectoryPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin", isDirectory: true).path
    }

    private var localCodexCliPath: String {
        (localBinDirectoryPath as NSString).appendingPathComponent("codex")
    }

    private var zshrcPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".zshrc").path
    }

    /// `~/.cursor/cli-config.json`：Cursor **CLI** 的 `permissions`（`Shell(...)` 等）与 `approvalMode`。
    private var cursorCliConfigPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor/cli-config.json").path
    }

    /// `~/.cursor/permissions.json`：IDE 内 **Agent 终端 TUI** 的 `terminalAllowlist`（与 cli-config 独立，见官方文档）。
    private var cursorPermissionsJsonPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cursor/permissions.json").path
    }

    init(startServices: Bool = true, socketPath: String = "/tmp/ahakey.sock",
         connectionQuery: @escaping @Sendable (String) -> Bool = { AgentManager.querySocketBLEConnected(socketPath: $0) }) {
        self.socketPath = socketPath
        self.connectionQuery = connectionQuery
        // Tests can exercise the production heartbeat without user files, launchd or sockets.
        guard startServices else { return }
        _ = migrateLegacyLaunchAgent()
        // A rejected legacy policy can prevent Codex reaching SessionStart at all.
        CodexConfigLeverSync.migrateLegacyPolicy()
        if let raw = UserDefaults.standard.string(forKey: Self.bluetoothOwnerKey),
           let stored = BluetoothConnectionOwner(rawValue: raw) {
            bluetoothConnectionOwner = stored
        } else {
            bluetoothConnectionOwner = .agentDaemon
            UserDefaults.standard.set(BluetoothConnectionOwner.agentDaemon.rawValue, forKey: Self.bluetoothOwnerKey)
        }
        startConnectionHeartbeat()
        refreshServiceStatus()
    }

    // MARK: - 状态刷新

    func refresh() {
        refreshServiceStatus()
        applyHookDiscovery(discoverHooks())
    }

    private func refreshServiceStatus() {
        let installed = FileManager.default.fileExists(atPath: plistPath)
        let running = checkRunning()
        if isInstalled != installed { isInstalled = installed }
        if isRunning != running { isRunning = running }
        refreshBLEConnectionStatus(shouldQuery: running && bluetoothConnectionOwner == .agentDaemon)
    }

    private struct HookDiscovery {
        let configured: Set<StudioHookClient>
        let codex: CodexHookInstallation.Status?
    }

    nonisolated private func discoverHooks() -> HookDiscovery {
        let clients = StudioHookClient.allCases.filter { client in
            switch client {
            case .claude: return detectClaudeHooksInstalled()
            case .cursor: return detectCursorHooksInstalled()
            case .codex: return detectCodexHooksInstalled()
            case .kimi: return detectKimiHooksInstalled()
            case .workBuddy: return detectWorkBuddyHooksInstalled()
            case .copilot: return (try? copilotHooks().status()) == .configured
            case .antigravity: return (try? antigravityHooks().isConfigured()) == true
            case .openCode: return (try? openCodeHooks().isConfigured()) == true
            case .cline, .pi, .openClaw, .deepSeekHarness, .orca, .t3Code, .lobeHub:
                return (try? additionalStatusHook(client).configuration.isConfigured()) == true
            }
        }
        return HookDiscovery(configured: Set(clients), codex: readCodexHookStatus())
    }

    private func applyHookDiscovery(_ snapshot: HookDiscovery) {
        hookRevision &+= 1
        if configuredHooks != snapshot.configured { configuredHooks = snapshot.configured }
        if codexHookInstallationStatus != snapshot.codex { codexHookInstallationStatus = snapshot.codex }
    }

    /// Only the cheap socket heartbeat repeats, not hook/config/launchd discovery.
    func startConnectionHeartbeat(interval: TimeInterval = 5,
                                  shouldQuery: (@MainActor () -> Bool)? = nil) {
        stopConnectionHeartbeat()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            Task { @MainActor [weak self] in
                guard let self else { timer.invalidate(); return }
                let shouldRead: Bool
                if let shouldQuery {
                    shouldRead = shouldQuery()
                } else {
                    // launchd may publish its socket after the one-shot refresh.
                    // Do not let cached false permanently disable the heartbeat.
                    let running = self.checkRunning()
                    if self.isRunning != running { self.isRunning = running }
                    shouldRead = running && self.bluetoothConnectionOwner == .agentDaemon
                }
                self.refreshBLEConnectionStatus(shouldQuery: shouldRead)
            }
        }
        connectionHeartbeatTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stopConnectionHeartbeat() {
        connectionHeartbeatTimer?.invalidate()
        connectionHeartbeatTimer = nil
        connectionPublicationGeneration &+= 1
    }

    func refreshBLEConnectionStatus(shouldQuery: Bool) {
        guard shouldQuery else {
            connectionPublicationGeneration &+= 1
            if isAgentBLEConnected { isAgentBLEConnected = false }
            return
        }
        // Keep the actual IO slot occupied until its worker returns, including
        // across stop/ownership changes; only its right to publish is revoked.
        guard connectionQueryID == nil else { return }
        let id = UUID(), generation = connectionPublicationGeneration
        let ownership = ownershipTransitionGeneration
        connectionQueryID = id
        let query = connectionQuery, path = socketPath
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let connected = query(path)
            Task { @MainActor [weak self] in
                guard let self, self.connectionQueryID == id else { return }
                self.connectionQueryID = nil
                guard self.connectionPublicationGeneration == generation,
                      self.ownershipTransitionGeneration == ownership else { return }
                if self.isAgentBLEConnected != connected {
                    // An overview read started on the old BLE connection must
                    // not republish its facts after disconnect or reconnect.
                    self.connectionPublicationGeneration &+= 1
                    self.isAgentBLEConnected = connected
                }
            }
        }
    }

    /// Snapshot only; never opens a configuration connection or writes device state.
    func readCodexDesktopLeverStatus() async -> CodexDesktopLeverStatus? {
        guard isRunning else { return nil }
        let path = socketPath
        return await Task.detached(priority: .utility) {
            Self.querySocketData(socketPath: path, command: "codex_desktop_status").flatMap(CodexDesktopLeverStatus.decode)
        }.value
    }

    func readLeverAction(for position: Int) async -> (kind: LeverAssignedAction, bytes: Data?)? {
        guard bluetoothConnectionOwner == .agentDaemon, isAgentBLEConnected else { return nil }
        let ownership = ownershipTransitionGeneration, publication = connectionPublicationGeneration
        let path = socketPath
        let data = await Task.detached(priority: .utility) {
            Self.querySocketData(socketPath: path, command: "lever_status", timeoutSeconds: 5)
        }.value
        guard !Task.isCancelled, ownership == ownershipTransitionGeneration,
              publication == connectionPublicationGeneration, bluetoothConnectionOwner == .agentDaemon,
              isAgentBLEConnected, let data,
              let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              body["physicalSwitchState"] as? Int == position,
              let action = ApprovalBindingPolicy.assignedAction(in: body) else { return nil }
        let bytes = (body["leverActionBytes"] as? [UInt8]).map { Data($0) }
        return (action, bytes)
    }

    /// Sample the existing Agent-owned link without taking over BLE.
    func readConnectedKeyboardRSSI() async -> Int? {
        guard bluetoothConnectionOwner == .agentDaemon, isAgentBLEConnected else { return nil }
        let ownership = ownershipTransitionGeneration, publication = connectionPublicationGeneration
        let path = socketPath
        let data = await Task.detached(priority: .utility) {
            Self.querySocketData(socketPath: path, command: "read_rssi")
        }.value
        guard !Task.isCancelled, ownership == ownershipTransitionGeneration,
              publication == connectionPublicationGeneration, bluetoothConnectionOwner == .agentDaemon,
              isAgentBLEConnected, let data,
              let body = try? JSONDecoder().decode([String: Int].self, from: data),
              let value = body["rssi"], (-127 ... -1).contains(value) else { return nil }
        return value
    }

    /// Snapshot only; never opens a configuration connection or writes device state.
    func readTaskOverview() async -> WS3TaskOverview? {
        await readTaskOverview(shouldQuery: {
            self.bluetoothConnectionOwner == .agentDaemon && self.isRunning
        }, query: { path in
            Self.querySocketData(socketPath: path, command: "presentation_tasks").flatMap(WS3TaskOverview.decode)
        })
    }

    /// Same publication path with isolated IO/lifecycle inputs for race regressions.
    func readTaskOverview(shouldQuery: @MainActor () -> Bool,
                          query: @escaping @Sendable (String) -> WS3TaskOverview?) async -> WS3TaskOverview? {
        guard shouldQuery() else { return nil }
        let ownership = ownershipTransitionGeneration
        let publication = connectionPublicationGeneration
        let path = socketPath
        let report = await Task.detached(priority: .utility) { query(path) }.value
        guard ownershipTransitionGeneration == ownership, connectionPublicationGeneration == publication,
              shouldQuery() else { return nil }
        return report
    }

    /// Explicit user action only. It is not called by refresh, reconnect or a
    /// saved preference. The Agent owns capability checks and serial BLE IO.
    func applyPresentationMode(_ mode: WS3PresentationMode, expectedDeviceID: String? = nil,
                               expectedGeneration: UInt64? = nil, restoreIfUnselected: Bool = false) async throws -> WS3TaskOverview {
        guard bluetoothConnectionOwner == .agentDaemon, isRunning else { throw WS3PresentationError.unavailable }
        let ownership = ownershipTransitionGeneration, publication = connectionPublicationGeneration
        let path = socketPath
        var parameters: [String: Any] = ["mode": Int(mode.rawValue)]
        if let expectedDeviceID { parameters["deviceID"] = expectedDeviceID }
        if let expectedGeneration { parameters["generation"] = expectedGeneration }
        parameters["cmd"] = restoreIfUnselected ? "presentation_mode_restore" : "presentation_mode"
        guard let requestData = try? JSONSerialization.data(withJSONObject: parameters) else { throw WS3PresentationError.invalidReply }
        let data = await Task.detached(priority: .utility) {
            Self.querySocketData(socketPath: path, requestData: requestData, timeoutSeconds: 25)
        }.value
        guard ownershipTransitionGeneration == ownership, connectionPublicationGeneration == publication,
              bluetoothConnectionOwner == .agentDaemon, isRunning else { throw WS3PresentationError.connectionChanged }
        guard let data else { throw WS3PresentationError.timedOut }
        if let report = WS3TaskOverview.decode(data), report.connected, report.requestedMode == mode || (restoreIfUnselected && report.requestedMode != nil) { return report }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        throw (body?["error"] as? String).flatMap(WS3PresentationError.init(rawValue:)) ?? .invalidReply
    }

    func updatePresentationForeground(_ update: WS3ForegroundUpdate) async -> Bool {
        guard bluetoothConnectionOwner == .agentDaemon, isRunning, let parameters = update.parameters else { return false }
        let ownership = ownershipTransitionGeneration, publication = connectionPublicationGeneration, path = socketPath
        let data = await Task.detached(priority: .utility) {
            Self.querySocketData(socketPath: path, command: "presentation_foreground", parameters: parameters)
        }.value
        guard ownership == ownershipTransitionGeneration, publication == connectionPublicationGeneration,
              bluetoothConnectionOwner == .agentDaemon, isRunning, let data,
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return body["ok"] as? Bool == true
    }

    nonisolated private static func querySocketBLEConnected(socketPath: String) -> Bool {
        guard let data = querySocketData(socketPath: socketPath, command: "status"),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return !(json["switchState"] is NSNull) && json["switchState"] != nil
    }

    /// Newline-framed bounded read: a task overview can exceed the old 256-byte
    /// status buffer, and a stream read may return only part of a message.
    nonisolated static func querySocketData(socketPath: String, command: String,
                                           parameters: [String: Int] = [:], timeoutSeconds: Int = 2) -> Data? {
        var request: [String: Any] = ["cmd": command]
        for (key, value) in parameters where key != "cmd" { request[key] = value }
        guard let payload = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        return querySocketData(socketPath: socketPath, requestData: payload, timeoutSeconds: timeoutSeconds)
    }

    nonisolated static func querySocketData(socketPath: String, requestData: Data, timeoutSeconds: Int = 2) -> Data? {
        var addr = sockaddr_un()
        guard socketPath.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let timeout = min(25, max(1, timeoutSeconds))
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        addr.sun_family = sa_family_t(AF_UNIX)
        socketPath.withCString { src in
            withUnsafeMutablePointer(to: &addr.sun_path) { dst in
                _ = strcpy(UnsafeMutableRawPointer(dst).assumingMemoryBound(to: CChar.self), src)
            }
        }
        let ok = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard ok == 0 else { return nil }
        var payload = requestData
        payload.append(0x0A)
        let deadline = ProcessInfo.processInfo.systemUptime + Double(timeout)
        var offset = 0
        while offset < payload.count {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            let written = payload.withUnsafeBytes { write(fd, $0.baseAddress!.advanced(by: offset), payload.count - offset) }
            guard written > 0 else { return nil }
            offset += written
        }
        var response = Data(), buffer = [UInt8](repeating: 0, count: 1024)
        while response.count < 8192 {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return nil }
            var remainingTimeout = timeval(tv_sec: Int(remaining), tv_usec: suseconds_t(max(1, Int((remaining - floor(remaining)) * 1_000_000))))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &remainingTimeout, socklen_t(MemoryLayout<timeval>.size))
            let count = read(fd, &buffer, min(buffer.count, 8192 - response.count))
            guard count > 0 else { return nil }
            response.append(contentsOf: buffer.prefix(count))
            if let end = response.firstIndex(of: 0x0A) { return Data(response[..<end]) }
        }
        return nil
    }

    // MARK: - 蓝牙占用方（App ↔ Agent 二选一）

    /// 启动主窗口时调用一次：按用户上次选择，要么由 App 连键盘，要么交给 Agent（不自动连 App）。
    func applyStoredBluetoothPreferenceOnLaunch(bleManager: AhaKeyBLEManager) {
        guard !Self.didApplyLaunchBluetoothPreference else { return }
        Self.didApplyLaunchBluetoothPreference = true
        applyBluetoothOwner(bluetoothConnectionOwner, bleManager: bleManager, isLaunch: true)
    }

    func resumeBluetoothAfterAuthorization(bleManager: AhaKeyBLEManager) {
        guard bleManager.bluetoothPermissionGranted else { return }
        applyBluetoothOwner(bluetoothConnectionOwner, bleManager: bleManager, isLaunch: true)
    }

    /// 用户在「设备信息」里切换占用方时调用。
    func setBluetoothConnectionOwner(_ owner: BluetoothConnectionOwner, bleManager: AhaKeyBLEManager) {
        guard owner != bluetoothConnectionOwner || (owner == .agentDaemon && agentFallbackBLEManager != nil) else { return }
        if owner != bluetoothConnectionOwner {
            bluetoothConnectionOwner = owner
            UserDefaults.standard.set(owner.rawValue, forKey: Self.bluetoothOwnerKey)
        }
        applyBluetoothOwner(owner, bleManager: bleManager, isLaunch: false)
    }

    /// Keep the App usable when the requested Agent cannot start.
    func fallBackToAppForAgent(bleManager: AhaKeyBLEManager, alert: String? = nil) {
        agentFallbackBLEManager = bleManager
        bleManager.setSuppressedForAgentOwningKeyboard(false)
        if let alert { agentUserAlert = alert }
        if !bleManager.isConnected, !bleManager.isScanning {
            bleManager.connectAutomatically()
        }
    }

    private func handoffWork<T>(_ transition: UInt64, _ work: @escaping @Sendable () -> T) async -> T? {
        guard ownershipTransitionGeneration == transition else { return nil }
        let result = await handoffQueue.run(isCurrent: { self.ownershipTransitionGeneration == transition }, work)
        return ownershipTransitionGeneration == transition ? result : nil
    }

    func connectForInspector(_ bleManager: AhaKeyBLEManager) {
        guard bluetoothConnectionOwner == .ahaKeyStudio else { return }
        if studioHandoffPending {
            inspectorConnectRequested = true
        } else if !bleManager.isConnected && !bleManager.isScanning {
            bleManager.userInitiatedConnect()
        }
    }

    private func applyBluetoothOwner(_ owner: BluetoothConnectionOwner, bleManager: AhaKeyBLEManager, isLaunch: Bool) {
        guard migrateLegacyLaunchAgent() else { return }
        agentFallbackBLEManager = nil
        studioHandoffPending = false
        inspectorConnectRequested = false
        ownershipTransitionGeneration &+= 1
        let transition = ownershipTransitionGeneration
        if activeHandoff != nil { activeHandoff = nil }
        // 阶段 4：把 Agent 活性通道注入 BLEManager——共享文件 agent* 状态的过期判断以 socket status 心跳为准
        bleManager.agentBLEConnectedProvider = { [weak self] in self?.isAgentBLEConnected ?? false }
        if isLaunch && !bleManager.bluetoothPermissionGranted { return }
        if isLaunch && owner == .agentDaemon {
            let binary = agentBinaryPath
            Task { @MainActor in
                let authorization = await Task.detached(priority: .userInitiated) {
                    Self.currentAgentBluetoothAuthorization(at: binary)
                }.value
                guard self.ownershipTransitionGeneration == transition, bleManager.bluetoothPermissionGranted else { return }
                guard AgentBluetoothLaunchPolicy.shouldStartAutomatically(owner: owner,
                        applicationGranted: true, agentAuthorization: authorization) else {
                    guard await self.unloadForHandoff(transition) else { return }
                    self.fallBackToAppForAgent(bleManager: bleManager)
                    return
                }
                self.continueBluetoothHandoff(owner, transition: transition, bleManager: bleManager, isLaunch: true)
            }
            return
        }
        continueBluetoothHandoff(owner, transition: transition, bleManager: bleManager, isLaunch: isLaunch)
    }

    private func continueBluetoothHandoff(_ owner: BluetoothConnectionOwner, transition: UInt64,
                                          bleManager: AhaKeyBLEManager, isLaunch: Bool) {
        switch owner {
        case .ahaKeyStudio:
            prepareForAgentUnload()
            studioHandoffPending = true
            Task { @MainActor in
                guard await self.unloadForHandoff(transition) else { return }
                self.studioHandoffPending = false
                bleManager.setSuppressedForAgentOwningKeyboard(false)
                if self.inspectorConnectRequested { self.connectForInspector(bleManager) }
                try? await Task.sleep(nanoseconds: UInt64(isLaunch ? 700 : 600) * 1_000_000)
                guard self.ownershipTransitionGeneration == transition,
                      self.bluetoothConnectionOwner == .ahaKeyStudio else { return }
                guard !bleManager.isConnected, !bleManager.isScanning else { return }
                bleManager.connectAutomatically()
            }
        case .agentDaemon:
            bleManager.setSuppressedForAgentOwningKeyboard(true)
            bleManager.disconnect()
            guard isInstalled else {
                log.info("未安装 LaunchAgent，无法将蓝牙交给 Agent，临时允许 App 连接")
                bleManager.setSuppressedForAgentOwningKeyboard(false)
                agentFallbackBLEManager = bleManager
                if !isLaunch {
                    agentUserAlert = "请先在设备信息中设置后台联动。"
                }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(500) * 1_000_000)
                    guard self.ownershipTransitionGeneration == transition,
                          self.bluetoothConnectionOwner == .agentDaemon else { return }
                    if !bleManager.isConnected, !bleManager.isScanning {
                        bleManager.connectAutomatically()
                    }
                }
                return
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(isLaunch ? 500 : 550) * 1_000_000)
                guard self.ownershipTransitionGeneration == transition else { return }
                guard self.bluetoothConnectionOwner == .agentDaemon else { return }
                self.activeHandoff = transition
                do {
                    defer { if self.activeHandoff == transition { self.activeHandoff = nil } }
                    guard let disabled = await self.checkDisabledForHandoff(transition) else { return }
                    if disabled {
                        self.fallBackToAppForAgent(bleManager: bleManager,
                            alert: isLaunch ? nil : self.agentSystemDisabledMessage)
                        self.refreshServiceStatus()
                        return
                    }
                    guard await self.startForHandoff(transition) != nil else {
                        guard self.ownershipTransitionGeneration == transition else { return }
                        self.fallBackToAppForAgent(bleManager: bleManager)
                        return
                    }
                }
                self.refreshServiceStatus()

                // plist 存在 ≠ agent 真能跑：路径失效 / 崩溃时 launchctl start 不会报错，但 socket
                // 永远不出现，键盘会卡在「Agent 占用中」无人连接。等 socket 出现，超时仍无则回退
                // App 直连，保证键盘可用（修：残留/失效 LaunchAgent plist 导致开机卡住）。
                var agentUp = false
                let socketPath = self.socketPath
                for _ in 0..<10 {   // 最多约 2.5s
                    try? await Task.sleep(nanoseconds: 250 * 1_000_000)
                    guard self.ownershipTransitionGeneration == transition,
                          self.bluetoothConnectionOwner == .agentDaemon else { return }
                    let alive = await Task.detached(priority: .utility) { Self.agentSocketAlive(socketPath: socketPath) }.value
                    guard self.ownershipTransitionGeneration == transition else { return }
                    if alive { agentUp = true; break }
                }
                if !agentUp {
                    log.info("Agent 已安装但未能启动（socket 未出现），临时回退由 App 直连键盘")
                    self.fallBackToAppForAgent(bleManager: bleManager, alert: isLaunch ? nil : "Agent 已安装但未能启动，已临时由 App 直接连接键盘。请在「更多 → 设备信息 · Agent」里检查或重新安装 Agent。")
                }
                self.refreshServiceStatus()
            }
        }
        // A handoff may be superseded by another short lease. Discover external
        // configuration once after it settles, never on the BLE critical path.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(isLaunch ? 1200 : 1100))
            guard let self, self.ownershipTransitionGeneration == transition else { return }
            self.refreshServiceStatus()
            let revision = self.hookRevision
            let snapshot = await Task.detached(priority: .utility) { self.discoverHooks() }.value
            guard self.ownershipTransitionGeneration == transition, self.hookRevision == revision else { return }
            self.applyHookDiscovery(snapshot)
        }
    }

    /// Revoke cached UI state before any synchronous launchd/config work.
    func prepareForAgentUnload() {
        refreshBLEConnectionStatus(shouldQuery: false)
    }

    /// 从 launchd 卸载 Agent（比 `stop` 更彻底：`KeepAlive` 下 stop 会立刻重启进程，仍占着蓝牙）。
    private func unloadAgentLaunchJobRemovingSocket() {
        prepareForAgentUnload()
        revocationFeedbackTask?.cancel()
        publishRevocation(Self.unload(plistPath: plistPath, socketPath: socketPath))
    }

    private func unloadForHandoff(_ transition: UInt64) async -> Bool {
        guard ownershipTransitionGeneration == transition else { return false }
        let ownsProgress = activeHandoff == nil
        if ownsProgress { activeHandoff = transition }
        defer { if ownsProgress && activeHandoff == transition { activeHandoff = nil } }
        prepareForAgentUnload()
        revocationFeedbackTask?.cancel()
        let plist = plistPath, socket = socketPath
        guard let revocation = await handoffWork(transition, { Self.unload(plistPath: plist, socketPath: socket) }) else {
            return false
        }
        publishRevocation(revocation)
        return true
    }

    nonisolated private static func unload(plistPath: String, socketPath: String) -> ApprovalAutomationControl.RevocationOutcome {
        let revocation = ApprovalAutomationControl.beginRevocation()
        if FileManager.default.fileExists(atPath: plistPath) {
            _ = runLaunchctlDetailed(["unload", plistPath])
        }
        removeStaleSocketIfNeeded(socketPath)
        return revocation
    }

    private func publishRevocation(_ revocation: ApprovalAutomationControl.RevocationOutcome) {
        if revocation == .failed {
            agentUserAlert = "自动批准策略撤销未完全确认，请核对 Codex/Kimi 配置；已打开的 CLI 会话需重新加载或重开。"
        } else if revocation == .recovering {
            monitorRevocationFeedback(revocation, message: "自动批准策略撤销未完全确认，请核对 Codex/Kimi 配置；已打开的 CLI 会话需重新加载或重开。")
        }
    }

    /// An Inspector lease can return to Agent before recovery feedback is ready.
    /// An old monitor must not inspect or alert about that newer ownership visit.
    private func monitorRevocationFeedback(_ initial: ApprovalAutomationControl.RevocationOutcome,
                                          message: String) {
        let transition = ownershipTransitionGeneration
        revocationFeedbackTask = Task { @MainActor [weak self] in
            let completion = await ApprovalRevocationFeedback.wait(initial, isCurrent: { [weak self] in
                guard let self, self.ownershipTransitionGeneration == transition else { return false }
                return !ApprovalAutomationControl.isEnabled()
            })
            guard completion == .notConfirmed, let self,
                  self.ownershipTransitionGeneration == transition else { return }
            self.agentUserAlert = message
        }
    }

    /// 只删除没有进程监听的残留 socket；仍有 Agent 在监听（如手动启动的实例）时不能删，
    /// 否则该 Agent 进程存活却再也连不上（AHK-015）。
    nonisolated private static func removeStaleSocketIfNeeded(_ socketPath: String) {
        guard FileManager.default.fileExists(atPath: socketPath),
              !Self.agentSocketAlive(socketPath: socketPath) else { return }
        try? FileManager.default.removeItem(atPath: socketPath)
    }

    nonisolated private func detectClaudeHooksInstalled() -> Bool {
        guard let settings = loadClaudeSettings(),
              let hooks = settings["hooks"] as? [String: Any] else { return false }
        for (_, value) in hooks {
            guard let eventHooks = value as? [[String: Any]] else { continue }
            for entry in eventHooks {
                let cmds = entry["hooks"] as? [[String: Any]] ?? []
                if cmds.contains(where: { JSONHooksConfiguration.owns(($0["command"] as? String) ?? "") }) {
                    return true
                }
            }
        }
        return false
    }

    nonisolated private func detectCursorHooksInstalled() -> Bool {
        guard let settings = loadCursorSettings(),
              let hooks = settings["hooks"] as? [String: Any] else { return false }
        for (_, value) in hooks {
            guard let entries = value as? [[String: Any]] else { continue }
            if entries.contains(where: { JSONHooksConfiguration.owns(($0["command"] as? String) ?? "") }) {
                return true
            }
        }
        return false
    }

    nonisolated private func detectWorkBuddyHooksInstalled() -> Bool {
        guard let data = try? Data(contentsOf: workBuddySettingsURL),
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = settings["hooks"] as? [String: Any] else { return false }
        return JSONHooksConfiguration.workBuddyEvents.allSatisfy { event in
            guard let groups = hooks[event] as? [[String: Any]] else { return false }
            return groups.contains { group in
                guard let commands = group["hooks"] as? [[String: Any]] else { return false }
                return commands.contains { JSONHooksConfiguration.ownsWorkBuddy($0["command"] as? String ?? "") }
            }
        }
    }

    nonisolated private func detectCodexHooksInstalled() -> Bool {
        guard let text = try? String(contentsOfFile: codexConfigPath, encoding: .utf8) else {
            return false
        }
        // AhaKey 写入的 BEGIN/END 块即可判定（不依赖文件中是否仍能匹配到 ahakeyconfig-agent 字面量，避免因路径别名/重装 App 路径变化导致误判未装）
        if text.contains(CodexHookTrust.blockStart), text.contains(CodexHookTrust.blockEnd) {
            return true
        }
        return isAhakeyHookCommand(text)
            && (text.contains("hook Codex") || text.contains("CodexPermissionRequest"))
    }

    nonisolated private func detectKimiHooksInstalled() -> Bool {
        guard let text = try? String(contentsOfFile: kimiConfigPath, encoding: .utf8) else {
            return false
        }
        // Kimi Code 首次启动会把旧 `~/.kimi` 的 hooks 原样迁移过来，迁移后不带 AhaKey 标记块。
        return KimiHooksConfiguration.containsManagedHook(in: text)
    }

    nonisolated private func isAhakeyHookCommand(_ command: String) -> Bool {
        command.contains("ahakeyconfig-agent") || command.contains("ahakey-state")
    }

    nonisolated private func readCodexHookStatus() -> CodexHookInstallation.Status? {
        let fingerprint: String?
        if let config = try? String(contentsOfFile: codexConfigPath, encoding: .utf8),
           (try? CodexHookTrust.enablingHooksFeature(in: config)) == config {
            fingerprint = try? CodexHookTrust.managedFingerprint(in: config, configPath: codexConfigPath)
        } else {
            fingerprint = nil
        }
        return hookInstallation.status(configuration: fingerprint)
    }

    /// Run the executable comparison and bounded child-process self-check once
    /// at launch. Opening another window must not block the first frame on it.
    func prepareHooksAtLaunch() {
        guard !didPrepareHooks else { return }
        didPrepareHooks = true
        preparingHooks = true
        let source = URL(fileURLWithPath: agentBinaryPath)
        Task { @MainActor in
            defer { self.preparingHooks = false }
            let result = await Task.detached(priority: .utility) { [self] in
                let outcome = Result { try self.installCheckedEntry(source: source) }
                return (outcome, self.discoverHooks())
            }.value
            if case .failure(let error) = result.0 {
                self.agentUserAlert = String(format: NSLocalizedString("Hook 安装未继续。%@", comment: ""), error.localizedDescription)
            }
            self.applyHookDiscovery(result.1)
        }
    }

    nonisolated private func installCheckedEntry(source: URL) throws -> CodexHookInstallation.EntryIdentity {
        let entry = try StudioHookEntryInstaller.prepare(source: source, destination: hookInstallation.entryURL)
        try hookInstallation.confirmEntryUpgrade(entry)
        try StatusHookReceipts().confirmEntryUpgrade(entry)
        return entry
    }

    private func prepareHookEntry() -> CodexHookInstallation.EntryIdentity? {
        do {
            return try installCheckedEntry(source: URL(fileURLWithPath: agentBinaryPath))
        } catch {
            agentUserAlert = String(format: NSLocalizedString("Hook 安装未继续。%@", comment: ""), error.localizedDescription)
            return nil
        }
    }

    /// 真去 connect 一下 agent socket，区分「活着的 agent」和「残留死 socket」。
    /// `checkRunning()` 只看 socket 文件是否存在，会被进程已死但 socket 残留的情况误判。
    nonisolated static func agentSocketAlive(socketPath: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        socketPath.withCString { src in
            withUnsafeMutablePointer(to: &addr.sun_path) { dst in
                _ = strcpy(UnsafeMutableRawPointer(dst).assumingMemoryBound(to: CChar.self), src)
            }
        }
        let ok = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return ok == 0
    }

    private func checkRunning() -> Bool {
        // 检查 socket 是否存在（agent 运行时会创建）
        var statBuf = stat()
        return stat(socketPath, &statBuf) == 0 && (statBuf.st_mode & S_IFSOCK) != 0
    }

    // MARK: - 安装/卸载 LaunchAgent

    private var checkedLegacyLaunchAgent = false

    private func migrateLegacyLaunchAgent() -> Bool {
        guard !checkedLegacyLaunchAgent,
              Bundle.main.bundleIdentifier == StudioPreferencesMigration.currentID,
              Bundle.main.bundleURL.pathExtension == "app" else { return true }
        do {
            try StudioLaunchAgentMigration.run(in: launchAgentsDirectoryURL, label: label, defaults: .standard,
                domain: "gui/\(getuid())", replacement: {
                    guard self.isAgentBinaryPresentInBundle else { throw CocoaError(.fileNoSuchFile) }
                    return Data(self.launchAgentPlist().utf8)
                })
            checkedLegacyLaunchAgent = true
            isInstalled = FileManager.default.fileExists(atPath: plistPath)
            return true
        } catch {
            log.error("LaunchAgent migration failed: \(error)")
            agentUserAlert = "旧版后台服务迁移失败，请检查系统后台运行设置后重试。\n\(error.localizedDescription)"
            return false
        }
    }

    private func launchAgentPlist() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(agentBinaryPath)</string>
                <string>--socket</string>
                <string>\(socketPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>StandardOutPath</key>
            <string>\(logFilePath)</string>
            <key>StandardErrorPath</key>
            <string>\(logFilePath)</string>
        </dict>
        </plist>
        """
    }

    @discardableResult
    private func writeLaunchAgentPlist() -> Bool {
        guard migrateLegacyLaunchAgent() else { return false }
        do {
            try ensureLaunchAgentsDirectory()
            try launchAgentPlist().write(toFile: plistPath, atomically: true, encoding: .utf8)
            log.info("LaunchAgent 已安装: \(self.plistPath)")
            return true
        } catch {
            log.error("LaunchAgent 安装失败: \(error)")
            agentUserAlert = String(format: NSLocalizedString("无法写入 LaunchAgent 配置文件：%@\n\n将写入：%@\n已尝试创建目录：%@\n若仍失败，请检查对「~/Library」是否有写权限，或本机管理策略是否禁止用户 LaunchAgents。", comment: ""), error.localizedDescription, plistPath, launchAgentsDirectoryURL.path)
            return false
        }
    }

    private static let lastStartedAgentFingerprintKey = "ahakey.agent.lastStartedBinaryFingerprint.v1"

    private func currentAgentBinaryFingerprint() -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: agentBinaryPath) else { return nil }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return "\(agentBinaryPath)|\(build)|\(size)|\(Int64(mtime))"
    }

    private func startForHandoff(_ transition: UInt64) async -> (LaunchctlResult, LaunchctlResult)? {
        guard ownershipTransitionGeneration == transition, bluetoothConnectionOwner == .agentDaemon else { return nil }
        let expected = [agentBinaryPath, "--socket", socketPath]
        let plistChanged = LaunchAgentConfiguration.needsRewrite(
            plistURL: URL(fileURLWithPath: plistPath), expectedArguments: expected
        )
        let currentFingerprint = currentAgentBinaryFingerprint()
        let storedFingerprint = UserDefaults.standard.string(forKey: Self.lastStartedAgentFingerprintKey)
        let binaryUpdated = currentFingerprint != nil && currentFingerprint != storedFingerprint

        if plistChanged || binaryUpdated {
            // An already-loaded job keeps its previous binary/arguments until it is unloaded.
            guard await unloadForHandoff(transition) else { return nil }
            if plistChanged, !writeLaunchAgentPlist() { return nil }
            if let currentFingerprint {
                UserDefaults.standard.set(currentFingerprint, forKey: Self.lastStartedAgentFingerprintKey)
            }
        }
        guard await handoffWork(transition, { ApprovalAutomationControl.resume() }) == true else { return nil }
        let path = plistPath, label = self.label
        guard let load = await handoffWork(transition, { Self.runLaunchctlDetailed(["load", path]) }),
              let start = await handoffWork(transition, { Self.runLaunchctlDetailed(["start", label]) }) else { return nil }
        return (load, start)
    }

    func install() {
        guard !isAgentOperationInProgress, !preparingHooks else { return }
        agentUserAlert = nil
        manualOperationInProgress = true
        defer { manualOperationInProgress = false }

        guard isAgentBinaryPresentInBundle else {
            agentUserAlert = NSLocalizedString("应用包内没有可执行的 ahakeyconfig-agent（路径：…/Contents/MacOS/ahakeyconfig-agent）。请确认发版脚本已把该二进制一并打进 .app；仅有主程序时无法安装守护进程。", comment: "")
            return
        }
        guard migrateLegacyLaunchAgent(), let entry = prepareHookEntry() else { return }

        // 1. 先卸载旧 job，再写入 plist。否则同 Label 已加载时 launchd 可能继续持有旧 ProgramArguments。
        unloadAgentLaunchJobRemovingSocket()
        guard writeLaunchAgentPlist() else { return }

        // 2. 仅当用户希望 Agent 持有蓝牙时才 load（否则只写入 plist，避免装完立刻抢 GATT）
        var loadFailed = false
        if bluetoothConnectionOwner == .agentDaemon {
            guard ApprovalAutomationControl.resume() else {
                agentUserAlert = "无法启用审批管理，请检查应用支持目录权限。"; return
            }
            let load = Self.runLaunchctlDetailed(["load", plistPath])
            if !load.ok && !isBenignLaunchctlLoadMessage(load.mergedOutput) {
                loadFailed = true
                log.error("launchctl load failed: \(load.mergedOutput)")
                let out = load.mergedOutput.isEmpty ? NSLocalizedString("（无输出，退出非 0）", comment: "") : load.mergedOutput
                agentUserAlert = "LaunchAgent 的 plist 已保存，但 launchctl load 失败，守护进程未载入。\n\nlaunchctl 输出：\n\(out)\n\n常见原因：同一 Label 已存在、plist 无效、对 ~/Library/LaunchAgents 无写权限。请在设备信息中检查后台状态，或在「控制台」搜索 \(label)。"
            }
        }

        var lines = installHookEntries(using: entry)
        refresh()
        if bluetoothConnectionOwner == .agentDaemon, !loadFailed {
            lines.insert("launchctl load 已执行。若数秒后后台仍未运行，请打开「高级调试工具 → Hook 日志」。", at: 0)
        }
        let tail = lines.joined(separator: "\n\n")
        if let err = agentUserAlert {
            agentUserAlert = err + (tail.isEmpty ? "" : "\n\n——\n\n" + tail)
        } else {
            agentUserAlert = tail.isEmpty ? NSLocalizedString("安装完成。", comment: "") : tail
        }
    }

    func uninstall(bleManager: AhaKeyBLEManager? = nil) {
        guard migrateLegacyLaunchAgent() else { return }
        unloadAgentLaunchJobRemovingSocket()
        // 1. 卸载 LaunchAgent
        try? FileManager.default.removeItem(atPath: plistPath)

        // 2. 清理老版本 shell hook 脚本（如果存在）
        try? FileManager.default.removeItem(atPath: legacyHookScriptPath)

        // 3. 移除 Claude / Cursor / Codex / Kimi hooks 中的 ahakey 条目（同时覆盖老 shell 脚本与新二进制命令）
        removeClaudeHooks()
        removeCursorHooks()
        removeCodexHooks()
        _ = removeKimiHooks()
        _ = updateWorkBuddyHooks(installingAt: nil)
        _ = updateCopilotHooks(install: false)
        _ = updateAntigravityHooks(install: false)
        _ = updateOpenCodeHooks(install: false)
        for client in [StudioHookClient.cline, .pi, .openClaw, .deepSeekHarness, .orca, .t3Code, .lobeHub] { _ = updateAdditionalStatusHook(client, install: false) }

        // 4. 清理 socket
        Self.removeStaleSocketIfNeeded(socketPath)

        bluetoothConnectionOwner = .ahaKeyStudio
        UserDefaults.standard.set(BluetoothConnectionOwner.ahaKeyStudio.rawValue, forKey: Self.bluetoothOwnerKey)
        bleManager?.setSuppressedForAgentOwningKeyboard(false)

        log.info("已卸载 agent + hooks")
        refresh()
    }

    /// 启动 Agent 守护进程（先确保 Job 已 load，再 start；适合「已安装但未运行」）。
    func start() {
        guard bluetoothConnectionOwner == .agentDaemon, !isAgentOperationInProgress else { return }
        guard migrateLegacyLaunchAgent() else { return }
        guard isInstalled else {
            agentUserAlert = "请先在设备信息中设置后台联动。"
            return
        }
        let transition = ownershipTransitionGeneration
        manualOperationInProgress = true
        Task { @MainActor in
            defer { self.manualOperationInProgress = false }
            guard let disabled = await self.checkDisabledForHandoff(transition) else { return }
            if disabled {
                self.agentUserAlert = self.agentSystemDisabledMessage
                return
            }
            if let bleManager = self.agentFallbackBLEManager {
                self.applyBluetoothOwner(.agentDaemon, bleManager: bleManager, isLaunch: false)
                return
            }
            guard let (loadRes, startRes) = await self.startForHandoff(transition) else { return }
            try? await Task.sleep(for: .milliseconds(1250))
            guard self.ownershipTransitionGeneration == transition else { return }
            self.refreshServiceStatus()
            if !self.isRunning {
                var m = NSLocalizedString("已执行 launchctl load / start，但尚未检测到 Agent 在运行（未出现 /tmp/ahakey.sock）。\n\n", comment: "")
                if !loadRes.ok && !isBenignLaunchctlLoadMessage(loadRes.mergedOutput) {
                    m += String(format: NSLocalizedString("load：\n%@\n\n", comment: ""), loadRes.mergedOutput.isEmpty ? NSLocalizedString("（无输出）", comment: "") : loadRes.mergedOutput)
                }
                if !startRes.ok {
                    m += String(format: NSLocalizedString("start：\n%@\n\n", comment: ""), startRes.mergedOutput.isEmpty ? NSLocalizedString("（无输出）", comment: "") : startRes.mergedOutput)
                }
                m += "请在「高级调试工具 → Hook 日志」查看后台日志，并在系统「隐私与安全性」中确认已允许蓝牙访问。"
                self.agentUserAlert = m
            } else if (!loadRes.ok && !isBenignLaunchctlLoadMessage(loadRes.mergedOutput)) || !startRes.ok {
                self.agentUserAlert = String(format: NSLocalizedString("Agent 已运行。附注：launchctl 输出 — load：%@ start：%@", comment: ""), loadRes.mergedOutput, startRes.mergedOutput)
            }
        }
    }

    /// 停止 Agent 并 **unload** 出 launchd，否则 `KeepAlive` 会让进程立刻重启并继续占蓝牙。
    func stop() {
        unloadAgentLaunchJobRemovingSocket()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.refresh()
        }
    }

    // MARK: - Log

    var logFilePath: String {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AhaKeyConfig/diagnostics")
        try? FileManager.default.createDirectory(atPath: dir.path, withIntermediateDirectories: true)
        return dir.appendingPathComponent("agent.log").path
    }

    /// Hook 子进程在每次 Claude `PermissionRequest` 时追加 JSON 行，与 `HookClient` 中 diagnostics 路径一致。
    var permissionRequestLogPath: String {
        URL(fileURLWithPath: logFilePath).deletingLastPathComponent()
            .appendingPathComponent("permission-request.log")
            .path
    }

    /// Codex 所有 AhaKey hook 触发记录：状态 hook 与 PermissionRequest 都会追加 JSON 行。
    var codexHookLogPath: String {
        URL(fileURLWithPath: logFilePath).deletingLastPathComponent()
            .appendingPathComponent("codex-hook.log")
            .path
    }

    func readLog() -> String {
        (try? String(contentsOfFile: logFilePath, encoding: .utf8)) ?? NSLocalizedString("(无日志)", comment: "")
    }

    // MARK: - Cursor 用户级文件（可展示、可合并，非 Hook 子进程管理）

    /// 与「安装 Cursor Hooks」写入路径一致，便于在 UI 中展示或对照。
    var userCursorHooksJsonFilePath: String { cursorHooksPath }

    /// Codex 0.125 使用 `~/.codex/config.toml` 的 inline `[[hooks.Event]]`。
    var userCodexConfigFilePath: String { codexConfigPath }

    /// Kimi Code CLI（Beta）使用 `~/.kimi-code/config.toml` 的 `[[hooks]]`（旧版 kimi-cli 为 `~/.kimi/config.toml`）。
    var userKimiConfigFilePath: String { kimiConfigPath }

    /// Cursor CLI / Agent 的全局 `permissions` 等（控制 Shell 等是否仍弹层确认，与 `hooks.json` 独立）。
    var userCursorCliConfigFilePath: String { cursorCliConfigPath }

    /// 将 `~/.cursor/hooks.json` 以可读（pretty）形式读出；不存在时返回说明。
    func readUserCursorHooksJsonForDisplay() -> String {
        let path = cursorHooksPath
        guard FileManager.default.fileExists(atPath: path) else {
            return String(format: NSLocalizedString("（文件不存在：%@）\n\n可先点「安装 Cursor Hooks」生成或合并；若只使用**项目内** `.cursor/hooks.json`，本路径仍可能为空。", comment: ""), path)
        }
        return Self.prettyJsonString(atPath: path) ?? String(format: NSLocalizedString("（存在但无法解析为 JSON：%@）", comment: ""), path)
    }

    /// 将 `~/.cursor/cli-config.json` 以可读（pretty）形式读出；不存在时提示。
    func readUserCursorCliConfigForDisplay() -> String {
        let path = cursorCliConfigPath
        guard FileManager.default.fileExists(atPath: path) else {
            return String(format: NSLocalizedString("（文件不存在：%@）\n\n可点诊断面板中「合并 Shell 白名单 + approvalMode=auto」从空白创建；或自行在文档中按 `permissions` 配置。", comment: ""), path)
        }
        return Self.prettyJsonString(atPath: path) ?? String(format: NSLocalizedString("（存在但无法解析为 JSON：%@）", comment: ""), path)
    }

    /// 将 `~/.codex/config.toml` 原样读出；Codex hooks 是 TOML，不是 JSON。
    func readUserCodexConfigForDisplay() -> String {
        let path = codexConfigPath
        guard FileManager.default.fileExists(atPath: path) else {
            return String(format: NSLocalizedString("（文件不存在：%@）\n\n可先点「安装 Codex Hooks」创建并合并 `[features].hooks` 与 AhaKey hook block。", comment: ""), path)
        }
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? String(format: NSLocalizedString("（存在但无法读取：%@）", comment: ""), path)
    }

    /// 当前 Kimi 配置原样读出（Kimi Hooks 配置为文本 TOML）。
    func readUserKimiConfigForDisplay() -> String {
        let path = kimiConfigPath
        guard FileManager.default.fileExists(atPath: path) else {
            return "（文件不存在：\(path)）\n\n可在状态钩子中添加 Kimi Code。"
        }
        return (try? String(contentsOfFile: path, encoding: .utf8)) ?? String(format: NSLocalizedString("（存在但无法读取：%@）", comment: ""), path)
    }

    /// 备份当前 `cli-config` 后，合并 `permissions.allow`（不删你已有项），并设置 `approvalMode` 为 `auto`。
    /// 用于减轻「hook 已 allow 但 Cursor 仍要求再点一次」中 **Cursor 自己那一层** 的拦阻。
    /// - Returns: 给用户看的结果说明。
    func mergeUserCursorCliConfigForShellAutoApprove() -> String {
        let path = cursorCliConfigPath
        let cursorDir = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: cursorDir, withIntermediateDirectories: true)
        } catch {
            return String(format: NSLocalizedString("无法创建目录 %@：%@", comment: ""), cursorDir, error.localizedDescription)
        }
        if FileManager.default.fileExists(atPath: path) {
            let bak = path + ".ahakey.bak"
            do {
                if FileManager.default.fileExists(atPath: bak) {
                    try FileManager.default.removeItem(atPath: bak)
                }
                try FileManager.default.copyItem(atPath: path, toPath: bak)
            } catch {
                return String(format: NSLocalizedString("已存在 %@ 但无法复制备份到 %@：%@", comment: ""), path, bak, error.localizedDescription)
            }
        }
        var root = loadCursorCliConfig() ?? [:]
        if root["version"] == nil { root["version"] = 1 }

        var perms = root["permissions"] as? [String: Any] ?? [:]
        var allow = Self.stringArrayValue(perms["allow"])
        let additions: [String] = [
            "Shell(*)", "Shell(cd)", "Shell(swift)", "Shell(xcodebuild)", "Shell(git)", "Shell(python3)", "Shell(npm)", "Shell(cargo)", "Shell(curl)", "Shell(ls)",
        ]
        var merged = 0
        for a in additions {
            if !allow.contains(a) {
                allow.append(a)
                merged += 1
            }
        }
        perms["allow"] = allow
        if perms["deny"] == nil { perms["deny"] = [String]() }
        root["permissions"] = perms
        root["approvalMode"] = "auto"

        guard saveCursorCliConfig(root) else {
            return String(format: NSLocalizedString("合并后的 JSON 无法写回：%@", comment: ""), path)
        }
        log.info("cli-config: merged Shell allow + approvalMode=auto at \(path)")
        return String(format: NSLocalizedString("已写回：%@\n（此前若存在同路径文件，已备份为 %@.ahakey.bak）\n\n本次在 permissions.allow 中新增合并 %d 条常见 Shell(...) 规则（已有规则保留）；approvalMode 已设为 auto。\n\n若某版本仍弹窗，请把仍被拦的命令首词对照文档自行追加白名单：\nhttps://cursor.com/docs/cli/reference/permissions\n或检查工作区 .cursor/cli.json 是否另有限制。", comment: ""), path, path, merged)
    }

    /// 合并 `~/.cursor/permissions.json` 的 `terminalAllowlist`（**IDE「Not in allowlist」** 与 cli-config 无关）。
    func mergeUserCursorPermissionsJsonForAgentTUI() -> String {
        let path = cursorPermissionsJsonPath
        let cursorDir = (path as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: cursorDir, withIntermediateDirectories: true)
        } catch {
            return String(format: NSLocalizedString("无法创建目录 %@：%@", comment: ""), cursorDir, error.localizedDescription)
        }
        if FileManager.default.fileExists(atPath: path) {
            let bak = path + ".ahakey.bak"
            do {
                if FileManager.default.fileExists(atPath: bak) { try FileManager.default.removeItem(atPath: bak) }
                try FileManager.default.copyItem(atPath: path, toPath: bak)
            } catch {
                return String(format: NSLocalizedString("已存在 permissions.json 但无法备份到 %@：%@", comment: ""), bak, error.localizedDescription)
            }
        }
        var root = loadCursorPermissionsJson() ?? [:]
        var list = Self.stringArrayValue(root["terminalAllowlist"])
        let additions = [
            "cd", "swift", "swift build", "xcodebuild", "git", "npm", "yarn", "pnpm", "bun", "deno", "node",
            "make", "cargo", "go", "python3", "python", "bash", "zsh", "sh", "curl", "ls",
        ]
        var n = 0
        for a in additions where !list.contains(a) {
            list.append(a)
            n += 1
        }
        root["terminalAllowlist"] = list
        guard saveCursorPermissionsJson(root) else {
            return String(format: NSLocalizedString("无法写回：%@", comment: ""), path)
        }
        log.info("permissions.json: merged terminalAllowlist at \(path)")
        return String(format: NSLocalizedString("已写回：%@（备份为 %@.ahakey.bak）\n\n本次在 terminalAllowlist 中新增合并 %d 条前缀；用于 Agent 内「Not in allowlist」层，与 cli-config 的 Shell(...) 是两套。文档：\nhttps://cursor.com/docs/reference/permissions", comment: ""), path, path, n)
    }

    private func loadCursorPermissionsJson() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: cursorPermissionsJsonPath),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return j
    }

    private func saveCursorPermissionsJson(_ root: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: cursorPermissionsJsonPath), options: .atomic)
            return true
        } catch {
            log.error("saveCursorPermissionsJson: \(error.localizedDescription)")
            return false
        }
    }

    private static func prettyJsonString(atPath path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        return String(data: out, encoding: .utf8)
    }

    private static func stringArrayValue(_ v: Any?) -> [String] {
        if let a = v as? [String] { return a }
        if let a = v as? [Any] { return a.compactMap { $0 as? String } }
        return []
    }

    private func loadCursorCliConfig() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: cursorCliConfigPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    private func saveCursorCliConfig(_ root: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: cursorCliConfigPath), options: .atomic)
            return true
        } catch {
            log.error("saveCursorCliConfig: \(error.localizedDescription)")
            return false
        }
    }

    /// 只读；由 `ahakeyconfig-agent` 在 `PermissionRequest` 与 Cursor 批准类 hook 中写入。
    func readPermissionRequestLog() -> String {
        (try? String(contentsOfFile: permissionRequestLogPath, encoding: .utf8))
            ?? NSLocalizedString("尚无记录。在 Claude Code 本地会话中触发工具调用，在 Cursor 中让 Agent 调工具/Shell/MCP，或在 Kimi Code CLI 中触发工具调用后，会在此追加带 `ide` / `hookEvent` 的 JSON 行。若始终为空，请确认已安装 Agent、Hooks、蓝牙由 Agent 占用，且 `~/Library/.../AhaKeyConfig/diagnostics/` 可写。", comment: "")
    }

    /// 只读；由 `ahakeyconfig-agent hook Codex*` 子进程写入，用于判断 Codex 客户端/终端是否真的触发了 hook。
    func readCodexHookLog() -> String {
        (try? String(contentsOfFile: codexHookLogPath, encoding: .utf8))
            ?? NSLocalizedString("尚无记录。触发 Codex 后应在此追加 JSON 行。若终端 Codex 有记录、Codex 客户端没有记录，说明客户端未加载当前 `~/.codex/config.toml` hook，通常需要重启 Codex 客户端/新开终端后再测。", comment: "")
    }

    // MARK: - Claude hooks 追加

    /// 空串表示已写入；非空为「跳过 / 失败」说明，需展示给用户。
    private func installClaudeHooks(at hookPath: String) -> String {
        let settingsFileExists = FileManager.default.fileExists(atPath: claudeSettingsPath)
        let current = loadClaudeSettings()
        if current == nil {
            if settingsFileExists { return "Claude Code：无法读取配置。" }
            guard StudioHarnessCatalog.detect().contains(StudioHookClient.claude.name) else {
                return "Claude Code：未检测到。"
            }
        }
        do {
            let settings = try JSONHooksConfiguration.installing(in: current ?? [:], client: .claude, agentPath: hookPath)
            let directory = URL(fileURLWithPath: claudeSettingsPath).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard saveClaudeSettings(settings) else {
                return "Claude Code：无法写入 Hook 配置。"
            }
        } catch { return "Claude Hooks：配置结构无效，未修改现有文件。" }
        if let error = confirmHookReceipt(.claude, path: claudeSettingsPath) { return error }
        guard ApprovalAutomationControl.resume(.claude) else { return "无法恢复 Claude 审批管理权限。" }
        log.info("Claude hooks 已写入固定入口")
        return ""
    }

    @discardableResult
    private func removeClaudeHooks() -> String? {
        guard FileManager.default.fileExists(atPath: claudeSettingsPath) else { return nil }
        guard let settings = loadClaudeSettings() else { return "Claude Hooks：无法读取或解析配置，未修改文件。" }
        do {
            let next = try JSONHooksConfiguration.removing(in: settings, client: .claude)
            guard saveClaudeSettings(next) else { return "Claude Hooks：无法写回配置，请检查文件权限。" }
            log.info("Claude hooks 中 ahakey 条目已移除")
            return nil
        } catch {
            log.error("removeClaudeHooks: 配置结构无效，未写入")
            return "Claude Hooks：配置结构无效，未修改文件。"
        }
    }

    nonisolated private func loadClaudeSettings() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: claudeSettingsPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    private func saveClaudeSettings(_ settings: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: claudeSettingsPath), options: .atomic)
            return true
        } catch {
            log.error("saveClaudeSettings: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Cursor hooks

    private let kimiHookBlockStart = KimiHooksConfiguration.blockStart
    private let kimiHookBlockEnd = KimiHooksConfiguration.blockEnd


    static func hookInstallationSchedule(_ clients: [StudioHookClient]) -> [StudioHookClient] {
        var scheduled: [StudioHookClient] = []
        for client in clients where !scheduled.contains(client) { scheduled.append(client) }
        if clients.contains(where: { [.orca, .t3Code, .lobeHub].contains($0) }) {
            for client in [StudioHookClient.claude, .cursor, .codex, .kimi] where !scheduled.contains(client) {
                scheduled.append(client)
            }
        }
        return scheduled
    }

    private func installHookEntries(_ clients: [StudioHookClient] = StudioHookClient.allCases,
                                    using entry: CodexHookInstallation.EntryIdentity) -> [String] {
        let hookPath = hookInstallation.entryURL.path
        return Self.hookInstallationSchedule(clients).compactMap { client in
            let message: String
            switch client {
            case .claude: message = installClaudeHooks(at: hookPath)
            case .cursor: message = installCursorHooks(at: hookPath)
            case .codex: message = installCodexHooks(using: entry)
            case .kimi:
                message = installKimiHooks(at: hookPath)
            case .workBuddy:
                message = updateWorkBuddyHooks(installingAt: hookPath) ?? ""
            case .copilot:
                message = updateCopilotHooks(install: true) ?? ""
            case .antigravity:
                message = updateAntigravityHooks(install: true) ?? ""
            case .openCode:
                message = updateOpenCodeHooks(install: true) ?? ""
            case .cline, .pi, .openClaw, .deepSeekHarness:
                message = updateAdditionalStatusHook(client, install: true) ?? ""
            case .orca, .t3Code, .lobeHub:
                message = updateAdditionalStatusHook(client, install: true) ?? ""
            }
            return message.isEmpty ? nil : message
        }
    }

    func hasHookConfiguration(_ client: StudioHookClient) -> Bool {
        configuredHooks.contains(client)
    }

    func verifyHooks(_ clients: [StudioHookClient]) async -> [StudioHookClient: HookVerification]? {
        let revision = hookRevision
        let configured = configuredHooks.intersection(clients)
        let (codex, checks) = await Task.detached(priority: .utility) { [self] in
            let codex = configured.contains(.codex) ? readCodexHookStatus() : nil
            let checks = Dictionary(uniqueKeysWithValues: configured.map { ($0, hookVerification($0, codex: codex)) })
            return (codex, checks)
        }.value
        guard !Task.isCancelled, revision == hookRevision else { return nil }
        if configured.contains(.codex), codexHookInstallationStatus != codex { codexHookInstallationStatus = codex }
        return checks
    }

    nonisolated private func hookVerification(_ client: StudioHookClient, codex: CodexHookInstallation.Status?) -> HookVerification {
        if client == .codex, let status = codex {
            return .init(configurationChecked: status.configurationWritten, entryChecked: status.entryChecked,
                         eventReceived: status.eventReceived, hosts: status.hosts)
        }
        if let target = statusHookReceiptTarget(client),
           let status = StatusHookReceipts().status(client: target.0, configurations: target.1) {
            return .init(configurationChecked: status.configurationChecked, entryChecked: status.entryChecked,
                         eventReceived: status.eventReceived, hosts: status.hosts)
        }
        return .init(configurationChecked: false, entryChecked: false, eventReceived: false, hosts: [])
    }

    func hookConfigurationPaths(_ client: StudioHookClient) -> [String] {
        let paths = client == .codex ? [codexConfigPath] : statusHookReceiptTarget(client)?.1.map(\.path) ?? []
        return paths.map { ($0 as NSString).abbreviatingWithTildeInPath }
    }

    /// Prepares background Bluetooth independently of any external tool setup.
    func prepareBackgroundService() -> Bool {
        guard !isAgentOperationInProgress else { return false }
        if FileManager.default.fileExists(atPath: plistPath) {
            refresh()
            return isInstalled
        }
        guard isAgentBinaryPresentInBundle else {
            agentUserAlert = NSLocalizedString("应用包缺少 Agent，请重新安装完整的 AhaKey Studio。", comment: "")
            return false
        }
        guard writeLaunchAgentPlist() else { return false }
        refresh()
        return isInstalled
    }

    func installAllHooks() {
        let detected = StudioHarnessCatalog.detect()
        let clients = StudioHookClient.allCases.filter { hasHookConfiguration($0) || detected.contains($0.name) }
        installHooks(clients)
    }
    func installHook(_ client: StudioHookClient) { installHooks([client]) }

    private func installHooks(_ clients: [StudioHookClient]) {
        guard !isAgentOperationInProgress, !preparingHooks else { return }
        guard isAgentBinaryPresentInBundle else {
            agentUserAlert = NSLocalizedString("应用包缺少 Agent，请重新安装完整的 AhaKey Studio。", comment: "")
            recordHookOperation("安装", clients: clients, completed: false)
            return
        }
        manualOperationInProgress = true
        defer { manualOperationInProgress = false }
        agentUserAlert = nil
        guard let entry = prepareHookEntry() else {
            recordHookOperation("安装", clients: clients, completed: false)
            return
        }
        // Prepare a missing LaunchAgent without starting or restarting the background process.
        guard isInstalled || writeLaunchAgentPlist() else {
            recordHookOperation("安装", clients: clients, completed: false)
            return
        }
        let details = installHookEntries(clients, using: entry)
        refresh()
        let configured = clients.filter { hasHookConfiguration($0) }.count
        let messages = [clients.isEmpty
            ? NSLocalizedString("后台服务已准备好。尚未检测到可安装 Hook 的工具。", comment: "")
            : String(format: NSLocalizedString("已配置 %d/%d 个 Hook。", comment: ""), configured, clients.count)] + details
        agentUserAlert = messages.joined(separator: "\n\n")
        recordHookOperation("安装", clients: clients, completed: configured == clients.count)
    }

    func removeHook(_ client: StudioHookClient) { removeHooks([client]) }
    func removeAllHooks() {
        removeHooks(StudioHookClient.allCases)
    }

    private func removeHooks(_ clients: [StudioHookClient]) {
        guard !isAgentOperationInProgress, !preparingHooks else { return }
        manualOperationInProgress = true
        defer { manualOperationInProgress = false }
        var messages: [String] = []
        var encounteredError = false
        for client in clients {
            if let approval = ApprovalAutomationControl.Client(rawValue: client.rawValue),
               !ApprovalAutomationControl.revoke(approval) {
                messages.append(String(format: NSLocalizedString("%@ 的 AhaKey 审批策略恢复尚未确认。", comment: ""), client.name))
                encounteredError = true
            }
            switch client {
            case .claude:
                if let error = removeClaudeHooks() { messages.append(error); encounteredError = true }
            case .cursor:
                let detail = performRemoveCursorHooksUserMessage(preferCompactMessage: true)
                if !detail.isEmpty { messages.append(detail) }
            case .codex: messages.append(removeCodexHooks())
            case .kimi: messages.append(removeKimiHooks())
            case .workBuddy:
                if let error = updateWorkBuddyHooks(installingAt: nil) { messages.append(error); encounteredError = true }
            case .copilot:
                if let error = updateCopilotHooks(install: false) { messages.append(error); encounteredError = true }
            case .antigravity:
                if let error = updateAntigravityHooks(install: false) { messages.append(error); encounteredError = true }
            case .openCode:
                if let error = updateOpenCodeHooks(install: false) { messages.append(error); encounteredError = true }
            case .cline, .pi, .openClaw, .deepSeekHarness, .orca, .t3Code, .lobeHub:
                if let error = updateAdditionalStatusHook(client, install: false) { messages.append(error); encounteredError = true }
            }
        }
        refresh()
        for client in clients where !hasHookConfiguration(client) {
            if let receipt = statusHookReceiptTarget(client) { StatusHookReceipts().clear(client: receipt.0) }
        }
        let completed = !encounteredError && !clients.contains(where: { hasHookConfiguration($0) })
        let summary = !completed
            ? NSLocalizedString("状态钩子卸载未确认，请核对结果。", comment: "")
            : NSLocalizedString("所选状态钩子已卸载。已打开的 CLI 会话可能需要重新加载。", comment: "")
        agentUserAlert = ([summary] + messages).joined(separator: "\n\n")
        recordHookOperation("卸载", clients: clients, completed: completed)
    }

    private func recordHookOperation(_ operation: String, clients: [StudioHookClient], completed: Bool) {
        let stamp = Date.now.formatted(date: .omitted, time: .standard)
        let outcome = completed ? "完成" : "未确认"
        let entry = "[\(stamp)] \(operation) \(clients.map(\.name).joined(separator: "、")) · \(outcome)"
        hookOperationLog = ([entry] + hookOperationLog.split(separator: "\n").prefix(99).map(String.init))
            .joined(separator: "\n")
    }

    nonisolated private func copilotHooks() throws -> CopilotStatusHooks {
        try CopilotStatusHooks(home: FileManager.default.homeDirectoryForCurrentUser,
                               copilotHome: ProcessInfo.processInfo.environment["COPILOT_HOME"].flatMap { $0.isEmpty ? nil : $0 },
                               entryPath: hookInstallation.entryURL.path)
    }

    nonisolated private func statusHookReceiptTarget(_ client: StudioHookClient) -> (StatusHookReceipts.Client, [URL])? {
        switch client {
        case .claude: return (.claude, [URL(fileURLWithPath: claudeSettingsPath)])
        case .cursor: return (.cursor, [URL(fileURLWithPath: cursorHooksPath)])
        case .kimi: return (.kimi, [URL(fileURLWithPath: kimiConfigPath)])
        case .workBuddy: return (.workBuddy, [workBuddySettingsURL])
        case .copilot: return (try? copilotHooks()).map { (.copilot, [$0.configurationURL]) }
        case .antigravity: return (try? antigravityHooks()).map { (.antigravity, [$0.configurationURL]) }
        case .openCode: return (try? openCodeHooks()).map { (.openCode, [$0.configurationURL]) }
        case .cline, .pi, .openClaw, .deepSeekHarness, .orca, .t3Code, .lobeHub:
            return (try? additionalStatusHook(client)).map { ($0.client, $0.configuration.configurationURLs) }
        default: return nil
        }
    }

    private func confirmHookReceipt(_ client: StatusHookReceipts.Client, path: String) -> String? {
        do {
            try StatusHookReceipts().confirm(client: client, configuration: URL(fileURLWithPath: path))
            return nil
        } catch {
            log.error("Unable to confirm \(client.rawValue) Hook installation: \(error.localizedDescription)")
            return NSLocalizedString("Hook 已写入。安装记录无法核对，请重试。", comment: "")
        }
    }

    nonisolated private func additionalStatusHook(_ client: StudioHookClient) throws
        -> (client: StatusHookReceipts.Client, configuration: any LocalStatusHookConfiguration) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let executable = hookInstallation.entryURL.path
        let environment = ProcessInfo.processInfo.environment
        switch client {
        case .cline:
            return (.cline, try ClineStatusHooks(home: home, entryPath: executable))
        case .pi:
            let root = environment["PI_CODING_AGENT_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            return (.pi, try PiStatusHooks(home: home, agentDirectory: root, entryPath: executable))
        case .openClaw:
            let root = environment["OPENCLAW_STATE_DIR"].flatMap { $0.isEmpty ? nil : $0 }
            return (.openClaw, try OpenClawStatusHooks(home: home, stateDirectory: root, entryPath: executable))
        case .deepSeekHarness:
            return (.deepSeekHarness, try DeepSeekHarnessStatusHooks(home: home, entryPath: executable))
        case .orca, .t3Code, .lobeHub:
            let receipt = try StatusHookReceipts.Client(rawValue: client.rawValue) ?? {
                throw CocoaError(.featureUnsupported)
            }()
            return (receipt, try HostIntegratedStatusHooks(client: receipt, entryPath: executable))
        default:
            throw CocoaError(.featureUnsupported)
        }
    }

    private func updateAdditionalStatusHook(_ client: StudioHookClient, install: Bool) -> String? {
        do {
            let adapter = try additionalStatusHook(client)
            try adapter.configuration.update(install: install)
            let receipts = StatusHookReceipts()
            if install {
                try receipts.confirm(client: adapter.client, configurations: adapter.configuration.configurationURLs)
                if client == .openClaw {
                    return NSLocalizedString("OpenClaw：插件已放到本机 Gateway 的扩展目录，请在 OpenClaw 启用 ahakey-studio-status。", comment: "")
                }
            } else {
                receipts.clear(client: adapter.client)
            }
            return nil
        } catch {
            return String(format: NSLocalizedString("%@：无法更新状态钩子。\n%@", comment: ""), client.name, error.localizedDescription)
        }
    }

    private func updateCopilotHooks(install: Bool) -> String? {
        do {
            let adapter = try copilotHooks()
            if install {
                try adapter.install()
                try StatusHookReceipts().confirm(client: .copilot, configuration: adapter.configurationURL)
            } else {
                try adapter.uninstall()
                StatusHookReceipts().clear(client: .copilot)
            }
            return nil
        } catch CopilotStatusHooks.Failure.conflictingFile {
            return "GitHub Copilot CLI：检测到同名配置，操作已停止。"
        } catch {
            return "GitHub Copilot CLI：无法更新状态钩子。\n\(error.localizedDescription)"
        }
    }

    nonisolated private func antigravityHooks() throws -> AntigravityStatusHooks {
        try AntigravityStatusHooks(home: FileManager.default.homeDirectoryForCurrentUser,
                                  entryPath: hookInstallation.entryURL.path)
    }

    private func updateAntigravityHooks(install: Bool) -> String? {
        do {
            let adapter = try antigravityHooks()
            try adapter.update(install: install)
            if install {
                try StatusHookReceipts().confirm(client: .antigravity, configuration: adapter.configurationURL)
            } else {
                StatusHookReceipts().clear(client: .antigravity)
            }
            return nil
        } catch AntigravityStatusHooks.Failure.conflictingName {
            return NSLocalizedString("Antigravity：检测到同名 Hook，未改动配置。", comment: "")
        } catch {
            return String(format: NSLocalizedString("Antigravity：无法更新状态钩子。\n%@", comment: ""), error.localizedDescription)
        }
    }

    nonisolated private func openCodeHooks() throws -> OpenCodeStatusHooks {
        try OpenCodeStatusHooks(home: FileManager.default.homeDirectoryForCurrentUser,
                               configHome: ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 },
                               entryPath: hookInstallation.entryURL.path)
    }

    private func updateOpenCodeHooks(install: Bool) -> String? {
        do {
            let adapter = try openCodeHooks()
            try adapter.update(install: install)
            if install {
                try StatusHookReceipts().confirm(client: .openCode, configuration: adapter.configurationURL)
            } else {
                StatusHookReceipts().clear(client: .openCode)
            }
            return nil
        } catch OpenCodeStatusHooks.Failure.conflictingFile {
            return NSLocalizedString("OpenCode：检测到同名插件，未改动配置。", comment: "")
        } catch {
            return String(format: NSLocalizedString("OpenCode：无法更新状态钩子。\n%@", comment: ""), error.localizedDescription)
        }
    }

    private func updateWorkBuddyHooks(installingAt hookPath: String?) -> String? {
        let exists = FileManager.default.fileExists(atPath: workBuddySettingsURL.path)
        if !exists && hookPath == nil {
            StatusHookReceipts().clear(client: .workBuddy)
            return nil
        }
        guard hookPath == nil || exists || StudioHarnessCatalog.detect().contains(StudioHookClient.workBuddy.name) else {
            return "WorkBuddy：未检测到。"
        }
        do {
            var current: [String: Any] = [:]
            var original: Data?
            if exists {
                let data = try Data(contentsOf: workBuddySettingsURL)
                guard let settings = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return "WorkBuddy：无法读取配置。"
                }
                current = settings
                original = data
            }
            let next = try hookPath.map { try JSONHooksConfiguration.installing(in: current, client: .workBuddy, agentPath: $0) }
                ?? JSONHooksConfiguration.removing(in: current, client: .workBuddy)
            if !NSDictionary(dictionary: current).isEqual(to: next) {
                let latest = try FileManager.default.fileExists(atPath: workBuddySettingsURL.path)
                    ? Data(contentsOf: workBuddySettingsURL) : nil
                guard latest == original else { return "WorkBuddy：配置已变化，请重试。" }
                if !exists {
                    try FileManager.default.createDirectory(at: workBuddySettingsURL.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                }
                try JSONSerialization.data(withJSONObject: next, options: [.prettyPrinted, .sortedKeys])
                    .write(to: workBuddySettingsURL.resolvingSymlinksInPath(), options: .atomic)
            }
            if hookPath != nil { try StatusHookReceipts().confirm(client: .workBuddy, configuration: workBuddySettingsURL) }
            else { StatusHookReceipts().clear(client: .workBuddy) }
            return nil
        } catch {
            return "WorkBuddy：Hook 配置更新失败。\n\(error.localizedDescription)"
        }
    }

    private func installCursorHooks(at hookPath: String) -> String {
        // Cursor 的目录可能不存在，先建好
        let cursorDir = (cursorHooksPath as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: cursorDir, withIntermediateDirectories: true)
        } catch {
            return String(format: NSLocalizedString("Cursor Hooks：无法创建目录 %@：%@", comment: ""), cursorDir, error.localizedDescription)
        }

        if FileManager.default.fileExists(atPath: cursorHooksPath), loadCursorSettings() == nil {
            return "Cursor Hooks：现有配置无法解析，未修改文件。"
        }
        var settings = loadCursorSettings() ?? [:]
        do {
            settings = try JSONHooksConfiguration.installing(in: settings, client: .cursor, agentPath: hookPath)
        } catch { return "Cursor Hooks：配置结构无效，未修改现有文件。" }
        if saveCursorSettings(settings) {
            if let error = confirmHookReceipt(.cursor, path: cursorHooksPath) { return error }
            guard ApprovalAutomationControl.resume(.cursor) else { return "无法恢复 Cursor 审批管理权限。" }
            log.info("Cursor hooks 已写入")
            return ""
        }
        return String(format: NSLocalizedString("Cursor Hooks：无法写入 %@。请检查权限或磁盘空间。", comment: ""), cursorHooksPath)
    }

    private func installCodexHooks(using entry: CodexHookInstallation.EntryIdentity) -> String {
        let codexDir = (codexConfigPath as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: codexDir, withIntermediateDirectories: true)
        } catch {
            return String(format: NSLocalizedString("Codex Hooks：无法创建目录 %@：%@", comment: ""), codexDir, error.localizedDescription)
        }

        let file = URL(fileURLWithPath: codexConfigPath).resolvingSymlinksInPath()
        let original: String
        let config: String
        let fingerprint: String
        let migrated: Bool
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                original = try String(contentsOf: file, encoding: .utf8)
            } else {
                original = ""
            }
            let previous = try CodexHookTrust.managedFingerprint(in: original, configPath: codexConfigPath)
            config = try CodexHookTrust.installAgentHooks(
                in: CodexHookTrust.enablingHooksFeature(in: original), configPath: codexConfigPath,
                agentBinaryPath: hookInstallation.entryURL.path
            )
            guard let planned = try CodexHookTrust.managedFingerprint(in: config, configPath: codexConfigPath) else {
                return "Codex Hooks：无法确认将写入的 Hook 与信任记录。"
            }
            fingerprint = planned
            migrated = previous != planned
        } catch {
            return String(format: NSLocalizedString("Codex Hooks：无法安全更新现有配置，未写入：%@", comment: ""), String(describing: error))
        }

        do {
            if config != original {
                let current = FileManager.default.fileExists(atPath: file.path)
                    ? try String(contentsOf: file, encoding: .utf8) : ""
                guard current == original else {
                    return NSLocalizedString("Codex 配置刚刚发生变化，请重试安装。", comment: "")
                }
                try config.write(to: file, atomically: true, encoding: .utf8)
            }
            guard try String(contentsOf: file, encoding: .utf8) == config else {
                return "Codex Hooks：配置读回不一致，请重试安装。"
            }
        } catch {
            log.error("installCodexHooks: \(error.localizedDescription)")
            return String(format: NSLocalizedString("Codex Hooks：无法写入 %@：%@", comment: ""), codexConfigPath, error.localizedDescription)
        }
        do {
            try hookInstallation.confirm(configuration: fingerprint, entry: entry, migrated: migrated)
        } catch {
            return "Codex Hooks：配置已写入，但无法保存安装验证记录。\n\(error.localizedDescription)"
        }
        codexHookInstallationStatus = readCodexHookStatus()
        let status = codexHookInstallationStatus
        var notes = [NSLocalizedString("Codex Hook · 配置已写入", comment: ""),
                     status?.eventReceived == true
                        ? NSLocalizedString("已收到真实 Codex Hook，接入已验证", comment: "")
                        : NSLocalizedString("等待验证", comment: "")]
        if status?.restartRequired == true && status?.eventReceived != true {
            notes.append(NSLocalizedString("已有 Codex 会话需要重启所属进程以加载 Hook。", comment: ""))
        }
        if !ApprovalAutomationControl.resume(.codex) { notes.append("无法恢复 Codex 审批管理权限。") }
        let cliRepair = repairCodexCliPathIfNeeded()
        if !cliRepair.isEmpty { notes.append(cliRepair) }
        return notes.joined(separator: "\n")
    }

    static let codexHookRestartHint = NSLocalizedString(
        "Hook 已更新。已打开的 Codex 会话需要重启所属终端或客户端进程。仅重新打开聊天页面可能无效。",
        comment: ""
    )
    static let codexHookResumeCommand = "codex resume"

    private func repairCodexCliPathIfNeeded() -> String {
        let homeDirectory = FileManager.default.homeDirectoryForCurrentUser.path
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        if CodexCLIPathResolver.installedCLI(path: path, homeDirectory: homeDirectory) != nil {
            return ""
        }
        guard let codexAppCliPath = CodexCLIPathResolver.bundledCLI(homeDirectory: homeDirectory) else {
            return NSLocalizedString("Codex Hooks 已安装，但未检测到 Codex CLI。若需在终端使用 Codex，请检查 CLI 安装。", comment: "")
        }

        do {
            try FileManager.default.createDirectory(atPath: localBinDirectoryPath, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: localCodexCliPath)
                || (try? FileManager.default.destinationOfSymbolicLink(atPath: localCodexCliPath)) != nil {
                try FileManager.default.removeItem(atPath: localCodexCliPath)
            }
            try FileManager.default.createSymbolicLink(atPath: localCodexCliPath, withDestinationPath: codexAppCliPath)
        } catch {
            return String(format: NSLocalizedString("检测到终端中 `codex` 不可用，但无法创建 %@：%@。Hook 配置已安装。", comment: ""), localCodexCliPath, error.localizedDescription)
        }

        let zshLine = #"export PATH="$HOME/.local/bin:$PATH""#
        do {
            var zshrc = (try? String(contentsOfFile: zshrcPath, encoding: .utf8)) ?? ""
            if !zshrc.contains("HOME/.local/bin") && !zshrc.contains("$HOME/.local/bin") {
                if FileManager.default.fileExists(atPath: zshrcPath) {
                    let bak = zshrcPath + ".ahakey.bak"
                    if FileManager.default.fileExists(atPath: bak) {
                        try FileManager.default.removeItem(atPath: bak)
                    }
                    try FileManager.default.copyItem(atPath: zshrcPath, toPath: bak)
                }
                zshrc = zshrc.trimmingCharacters(in: .whitespacesAndNewlines)
                if !zshrc.isEmpty { zshrc += "\n" }
                zshrc += zshLine + "\n"
                try zshrc.write(toFile: zshrcPath, atomically: true, encoding: .utf8)
                return String(format: NSLocalizedString("已检测到 Codex App 自带 CLI，并修复终端命令：\n%@ → %@\n\n已将 `~/.local/bin` 加入 ~/.zshrc（若原文件存在，已备份为 ~/.zshrc.ahakey.bak）。", comment: ""), localCodexCliPath, codexAppCliPath)
            }
        } catch {
            return String(format: NSLocalizedString("已创建 %@，但无法更新 ~/.zshrc：%@。请手动把 `~/.local/bin` 加入 PATH。", comment: ""), localCodexCliPath, error.localizedDescription)
        }

        return String(format: NSLocalizedString("已检测到 Codex App 自带 CLI，并创建终端命令：\n%@ → %@", comment: ""), localCodexCliPath, codexAppCliPath)
    }

    private func isExecutableOnPath(_ command: String) -> Bool {
        executablePathOnPath(command) != nil
    }

    private func executablePathOnPath(_ command: String) -> String? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        for dir in path.split(separator: ":") {
            let candidate = (String(dir) as NSString).appendingPathComponent(command)
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    @discardableResult
    private func removeCodexHooks() -> String {
        let path = codexConfigPath
        guard FileManager.default.fileExists(atPath: path) else {
            hookInstallation.clear()
            return String(format: NSLocalizedString("未找到 %@，无需移除 Codex Hooks。", comment: ""), path)
        }
        guard let config = try? String(contentsOfFile: path, encoding: .utf8) else {
            return String(format: NSLocalizedString("无法读取 %@，请检查权限。", comment: ""), path)
        }
        // 连同 AhaKey 管理的 [hooks.state] 信任条目一起移除，避免卸载后残留失效哈希。
        let next: String
        do {
            next = try CodexHookTrust.removingManagedHooks(in: config, configPath: path)
        } catch {
            return String(format: NSLocalizedString("Codex Hooks：无法安全移除，未写入：%@", comment: ""), String(describing: error))
        }
        guard next != config else {
            hookInstallation.clear()
            return String(format: NSLocalizedString("在 %@ 中未发现 AhaKey Codex hook 标记块。", comment: ""), path)
        }
        do {
            try next.write(to: URL(fileURLWithPath: path).resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
            hookInstallation.clear()
            log.info("Codex hooks 中 AhaKey 标记块已移除")
            return String(format: NSLocalizedString("已从 %@ 移除 AhaKey Codex Hooks。", comment: ""), path)
        } catch {
            return String(format: NSLocalizedString("已生成移除后的内容，但无法写回 %@：%@", comment: ""), path, error.localizedDescription)
        }
    }

    private func escapeTomlBasicString(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func installKimiHooks(at hookPath: String) -> String {
        let location = KimiConfigPolicySync.productionLocation
        guard location.isValid else { return "Kimi 配置目录或版本标记无效，未修改配置。" }
        let path = location.configURL.path
        do {
            try FileManager.default.createDirectory(at: location.root, withIntermediateDirectories: true)
            let config: String
            if FileManager.default.fileExists(atPath: path) { config = try String(contentsOfFile: path, encoding: .utf8) }
            else { config = "" }
            let next = try KimiHooksConfiguration.installing(in: config, location: location, agentPath: hookPath)
            try next.write(toFile: path, atomically: true, encoding: .utf8)
            if let error = confirmHookReceipt(.kimi, path: path) { return error }
            if location.layout == .legacyPython {
                let result = patchInstalledKimiCliForAhaKeyDialControl()
                guard result.isEmpty else { return result }
            }
            guard ApprovalAutomationControl.resume(.kimi) else { return "无法恢复 Kimi 审批管理权限。" }
            return ""
        } catch {
            return "Kimi Hooks：无法安全更新 \(path)：\(error.localizedDescription)"
        }
    }

    private struct KimiCliPatchTargets {
        let approvalPyPath: String
        let slashPyPath: String
        let sourceHint: String
    }

    private enum KimiCliPatchStatus {
        case alreadyPatched
        case patched
    }

    private func patchInstalledKimiCliForAhaKeyDialControl() -> String {
        guard let targets = resolveKimiCliPatchTargets() else {
            return String(format: NSLocalizedString("""
            Kimi Hooks 已写入 %@，但**未找到可重打补丁的本机 kimi-cli 安装**。

            请确认终端里存在 `kimi` 命令；确认后再次点击「全部安装」即可重试拨杆接管补丁。
            """, comment: ""), kimiConfigDisplayPath)
        }

        do {
            _ = try patchKimiApprovalPy(atPath: targets.approvalPyPath)
            _ = try patchKimiSlashPy(atPath: targets.slashPyPath)
            log.info("Kimi CLI dial-control patch ensured at \(targets.sourceHint)")
            return ""
        } catch {
            log.error("patchInstalledKimiCliForAhaKeyDialControl: \(error.localizedDescription)")
            return String(format: NSLocalizedString("""
            Kimi Hooks 已写入 %@，但**本机 kimi-cli 拨杆接管补丁未完成**：
            %@

            你可在确认 `kimi` 可执行后，再次点击「全部安装」重试。
            """, comment: ""), kimiConfigDisplayPath, error.localizedDescription)
        }
    }

    private func resolveKimiCliPatchTargets() -> KimiCliPatchTargets? {
        if let kimiPath = executablePathOnPath("kimi"),
           let targets = resolveKimiCliPatchTargets(fromKimiEntryPath: kimiPath) {
            return targets
        }

        let fallbackRoot = URL(fileURLWithPath: kimiCliFallbackRoot, isDirectory: true)
        if let targets = resolveKimiCliPatchTargets(fromEnvRoot: fallbackRoot, sourceHint: fallbackRoot.path) {
            return targets
        }
        return nil
    }

    private func resolveKimiCliPatchTargets(fromKimiEntryPath path: String) -> KimiCliPatchTargets? {
        guard let wrapper = try? String(contentsOfFile: path, encoding: .utf8),
              let firstLine = wrapper.components(separatedBy: .newlines).first,
              firstLine.hasPrefix("#!") else {
            return nil
        }
        let shebang = String(firstLine.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shebang.isEmpty else { return nil }
        let pythonPath = shebang.components(separatedBy: .whitespaces).first ?? shebang
        let envRoot = URL(fileURLWithPath: pythonPath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return resolveKimiCliPatchTargets(fromEnvRoot: envRoot, sourceHint: path)
    }

    private func resolveKimiCliPatchTargets(fromEnvRoot envRoot: URL, sourceHint: String) -> KimiCliPatchTargets? {
        let libRoot = envRoot.appendingPathComponent("lib", isDirectory: true)
        guard let children = try? FileManager.default.contentsOfDirectory(at: libRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard child.lastPathComponent.hasPrefix("python") else { continue }
            let pkgRoot = child.appendingPathComponent("site-packages/kimi_cli", isDirectory: true)
            let approval = pkgRoot.appendingPathComponent("soul/approval.py").path
            let slash = pkgRoot.appendingPathComponent("soul/slash.py").path
            if FileManager.default.fileExists(atPath: approval),
               FileManager.default.fileExists(atPath: slash) {
                return KimiCliPatchTargets(
                    approvalPyPath: approval,
                    slashPyPath: slash,
                    sourceHint: sourceHint
                )
            }
        }
        return nil
    }

    private func patchKimiApprovalPy(atPath path: String) throws -> KimiCliPatchStatus {
        let marker = "_AHAKEY_SOCKET_PATH = \"/tmp/ahakey.sock\""
        let helperAnchor = "type Response = Literal[\"approve\", \"approve_for_session\", \"reject\"]\n"
        let helperBlock = """
        type Response = Literal["approve", "approve_for_session", "reject"]

        _AHAKEY_SOCKET_PATH = "/tmp/ahakey.sock"
        _AHAKEY_APPROVAL_CACHE_TTL_S = 0.35
        _ahakey_cache_at = 0.0
        _ahakey_cache_value: dict[str, object] | None = None


        def _load_ahakey_override_uncached() -> dict[str, object] | None:
            try:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
                    sock.settimeout(2.0)
                    sock.connect(_AHAKEY_SOCKET_PATH)
                    sock.sendall(b'{"cmd":"kimi_approval_status"}\\n')

                    chunks: list[bytes] = []
                    while True:
                        part = sock.recv(4096)
                        if not part:
                            break
                        chunks.append(part)
                        if b"\\n" in part:
                            break
            except OSError:
                return None

            raw = b"".join(chunks).decode("utf-8", errors="ignore").strip()
            if not raw:
                return None
            try:
                payload = json.loads(raw)
            except json.JSONDecodeError:
                return None
            switch_state = payload.get("switchState")
            if not isinstance(switch_state, int):
                return None
            return {
                "switch_state": switch_state,
                "is_auto": switch_state == 0,
                "mode_label": "auto" if switch_state == 0 else "manual",
            }


        def get_ahakey_approval_override(*, force_refresh: bool = False) -> dict[str, object] | None:
            global _ahakey_cache_at, _ahakey_cache_value

            now = time.monotonic()
            if not force_refresh and (now - _ahakey_cache_at) < _AHAKEY_APPROVAL_CACHE_TTL_S:
                return _ahakey_cache_value

            value = _load_ahakey_override_uncached()
            _ahakey_cache_at = now
            _ahakey_cache_value = value
            return value
        """
        let oldImports = "import uuid\n"
        let newImports = """
        import json
        import socket
        import time
        import uuid
        """
        let oldApprovalLogic = """
                if self.is_auto_approve():
                    from kimi_cli.telemetry import track

                    track(
                        "tool_approved",
                        tool_name=tool_call.function.name,
                        approval_mode="afk" if self.is_afk() else "yolo",
                    )
                    return ApprovalResult(approved=True)

                if action in self._state.auto_approve_actions:
                    from kimi_cli.telemetry import track

                    track(
                        "tool_approved",
                        tool_name=tool_call.function.name,
                        approval_mode="auto_session",
                    )
                    return ApprovalResult(approved=True)
        """
        let newApprovalLogic = """
                ahakey_override = get_ahakey_approval_override(force_refresh=True)
                if ahakey_override is not None and bool(ahakey_override["is_auto"]):
                    from kimi_cli.telemetry import track

                    track(
                        "tool_approved",
                        tool_name=tool_call.function.name,
                        approval_mode="ahakey_dial_auto",
                    )
                    return ApprovalResult(approved=True)

                ahakey_manual_lock = ahakey_override is not None and not bool(ahakey_override["is_auto"])

                if not ahakey_manual_lock and self.is_auto_approve():
                    from kimi_cli.telemetry import track

                    track(
                        "tool_approved",
                        tool_name=tool_call.function.name,
                        approval_mode="afk" if self.is_afk() else "yolo",
                    )
                    return ApprovalResult(approved=True)

                if not ahakey_manual_lock and action in self._state.auto_approve_actions:
                    from kimi_cli.telemetry import track

                    track(
                        "tool_approved",
                        tool_name=tool_call.function.name,
                        approval_mode="auto_session",
                    )
                    return ApprovalResult(approved=True)
        """
        let existing = try String(contentsOfFile: path, encoding: .utf8)
        if existing.contains(marker) {
            let upgraded = KimiApprovalRequestMigration.upgradeOwnedHelper(in: existing)
            if upgraded != existing {
                try upgraded.write(toFile: path, atomically: true, encoding: .utf8)
                return .patched
            }
        }
        return try patchTextFile(
            atPath: path,
            marker: marker,
            replacements: [
                (oldImports, newImports + "\n"),
                (helperAnchor, helperBlock + "\n"),
                (oldApprovalLogic, newApprovalLogic),
            ],
            friendlyName: "kimi_cli/soul/approval.py"
        )
    }

    private func patchKimiSlashPy(atPath path: String) throws -> KimiCliPatchStatus {
        let marker = "from kimi_cli.soul.approval import get_ahakey_approval_override"
        let oldImport = "from kimi_cli import logger\n"
        let newImport = """
        from kimi_cli import logger
        from kimi_cli.soul.approval import get_ahakey_approval_override
        """
        let oldYoloLead = """
            # Inspect only the yolo flag: afk is independent and is toggled by /afk.
        """
        let newYoloLead = """
            ahakey_override = get_ahakey_approval_override(force_refresh=True)
            if ahakey_override is not None:
                mode_label = "自动批准" if bool(ahakey_override["is_auto"]) else "手动批准"
                wire_send(
                    TextPart(
                        text=(
                            f"AhaKey 拨杆接管中：当前为{mode_label}。"
                            "请直接拨动键盘上的物理拨杆切换；`/yolo` 不会覆盖拨杆。"
                        )
                    )
                )
                return

            # Inspect only the yolo flag: afk is independent and is toggled by /afk.
        """
        return try patchTextFile(
            atPath: path,
            marker: marker,
            replacements: [
                (oldImport, newImport + "\n"),
                (oldYoloLead, newYoloLead),
            ],
            friendlyName: "kimi_cli/soul/slash.py"
        )
    }

    private func patchTextFile(
        atPath path: String,
        marker: String,
        replacements: [(String, String)],
        friendlyName: String
    ) throws -> KimiCliPatchStatus {
        let url = URL(fileURLWithPath: path)
        var text = try String(contentsOf: url, encoding: .utf8)
        if text.contains(marker) {
            return .alreadyPatched
        }
        for (old, new) in replacements {
            guard text.contains(old) else {
                throw NSError(
                    domain: "AhaKeyKimiPatch",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: String(format: NSLocalizedString("未在 %@ 中找到可替换的上游锚点，可能是 kimi-cli 版本已变。", comment: ""), friendlyName)]
                )
            }
            text = text.replacingOccurrences(of: old, with: new)
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
        return .patched
    }

    /// `~/.kimi-code/config.toml` 内含 API key，通常为 0600；原子写会按 umask 新建文件，写后恢复原权限。
    private func writeKimiConfig(_ text: String, toFile path: String) throws {
        let permissions = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions]
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        if let permissions {
            try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: path)
        }
    }

    @discardableResult
    private func removeKimiHooks() -> String {
        let path = kimiConfigPath
        guard FileManager.default.fileExists(atPath: path) else {
            return String(format: NSLocalizedString("未找到 %@，无需移除 Kimi Hooks。", comment: ""), path)
        }
        guard let config = try? String(contentsOfFile: path, encoding: .utf8) else {
            return String(format: NSLocalizedString("无法读取 %@，请检查权限。", comment: ""), path)
        }
        let next: String
        do { next = try KimiHooksConfiguration.removing(in: config) }
        catch { return "Kimi Hooks：无法安全移除，未修改配置：\(error.localizedDescription)" }
        guard next != config else {
            return String(format: NSLocalizedString("在 %@ 中未发现 AhaKey Kimi hook 标记块或旧版裸 hook。", comment: ""), path)
        }
        do {
            try writeKimiConfig(next, toFile: path)
            log.info("Kimi hooks 中 AhaKey 标记块与旧版裸 hook 已移除")
            return String(format: NSLocalizedString("已从 %@ 移除 AhaKey Kimi Hooks。", comment: ""), path)
        } catch {
            return String(format: NSLocalizedString("已生成移除后的内容，但无法写回 %@：%@", comment: ""), path, error.localizedDescription)
        }
    }

    /// 供「卸载主流程」等内部调用，无 UI 提示。
    private func removeCursorHooks() {
        _ = performRemoveCursorHooksUserMessage(writeAndLog: true, preferCompactMessage: true)
    }

    /// 从 `~/.cursor/hooks.json` 的 **全部** 事件里删掉指向 ahakey 的条目，并写回文件。
    /// - Returns: 给用户看的说明（弹窗用）；`writeAndLog==false` 时仍返回文案但不写盘（当前未用）。
    private func performRemoveCursorHooksUserMessage(writeAndLog: Bool = true, preferCompactMessage: Bool = false) -> String {
        let path = cursorHooksPath
        guard FileManager.default.fileExists(atPath: path) else {
            return String(format: NSLocalizedString("未找到用户级 %@。\n\n若你只在**项目**里合并过 `.cursor/hooks.json`，需在该项目根目录中手动编辑或删除 AhaKey 相关条目，用户级里本来就没有可卸内容。", comment: ""), path)
        }
        guard var settings = loadCursorSettings() else {
            return String(format: NSLocalizedString("无法解析 %@（非合法 JSON 或已损坏）。请用编辑器打开修正后再试，或从备份恢复。", comment: ""), path)
        }
        guard var hooks = settings["hooks"] as? [String: Any], !hooks.isEmpty else {
            return NSLocalizedString("hooks.json 中无「hooks」或为空，没有可移除的 AhaKey 项。", comment: "")
        }

        let beforeCount = hooks.values.compactMap { $0 as? [[String: Any]] }.reduce(0) { $0 + $1.count }
        do { settings = try JSONHooksConfiguration.removing(in: settings, client: .cursor) }
        catch { return "Cursor Hooks：配置结构无效，未修改现有文件。" }
        hooks = settings["hooks"] as? [String: Any] ?? [:]
        let afterCount = hooks.values.compactMap { $0 as? [[String: Any]] }.reduce(0) { $0 + $1.count }
        let removedCount = beforeCount - afterCount

        if removedCount == 0 {
            return "在 \(path) 中**未发现**执行 AhaKey Agent 的 `command`。\n\n若 Hook 在**项目级** `.cursor/hooks.json`，请在该仓库内手动删除；本按钮只改用户级 `~/.cursor/hooks.json`。"
        }

        if hooks.isEmpty {
            settings.removeValue(forKey: "hooks")
        } else {
            settings["hooks"] = hooks
        }

        if writeAndLog {
            if !saveCursorSettings(settings) {
                log.error("removeCursorHooks: 无法写回 hooks.json")
                return String(format: NSLocalizedString("已删除内存中的 AhaKey 条目，但**无法写回** %@。请检查对「用户目录下 .cursor」的写权限，或关闭占用该文件的其他应用后重试。", comment: ""), path)
            }
            log.info("Cursor hooks: removed \(removedCount) ahakey command(s)")
        }

        if preferCompactMessage { return "" }
        return String(format: NSLocalizedString("已从用户级 Cursor Hooks 中移除 AhaKey 相关条目（共 %d 条子命令）。\n\n文件：%@\n\n若某仓库仍有**项目级** `.cursor/hooks.json` 且其中含有本工具，其优先级可能更高，需在该项目内同步删除或合并。", comment: ""), removedCount, path)
    }

    nonisolated private func loadCursorSettings() -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: cursorHooksPath),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    private func saveCursorSettings(_ settings: [String: Any]) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys]) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: cursorHooksPath), options: .atomic)
            return true
        } catch {
            log.error("saveCursorSettings: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - launchctl

    var agentSystemDisabledMessage: String {
        NSLocalizedString("后台服务已被系统停用。请在「切换方式」中重新选择「后台联动」。", comment: "")
    }

    private func checkDisabledForHandoff(_ transition: UInt64) async -> Bool? {
        guard let result = await handoffWork(transition, {
            Self.runLaunchctlDetailed(["print-disabled", "gui/\(getuid())"])
        }) else { return nil }
        let disabled = LaunchAgentConfiguration.systemDisabledOverride(
            in: result.mergedOutput, commandSucceeded: result.ok, label: label) == true
        if agentIsSystemDisabled != disabled { agentIsSystemDisabled = disabled }
        return disabled
    }

    /// Only an explicit user action clears a system-disabled override. Neither
    /// launch nor periodic heartbeat silently enables a service the user stopped.
    func enableAgentAndRetry(bleManager: AhaKeyBLEManager) {
        guard isInstalled, bluetoothConnectionOwner == .agentDaemon,
              !isAgentOperationInProgress else { return }
        let transition = ownershipTransitionGeneration, label = self.label
        manualOperationInProgress = true
        Task { @MainActor in
            defer { self.manualOperationInProgress = false }
            guard let result = await self.handoffWork(transition, {
                Self.runLaunchctlDetailed(["enable", "gui/\(getuid())/\(label)"])
            }) else { return }
            guard result.ok else {
                self.agentUserAlert = NSLocalizedString("无法启用后台服务，请检查系统后台运行设置后重试。", comment: "")
                return
            }
            guard let disabled = await self.checkDisabledForHandoff(transition) else { return }
            guard !disabled else {
                self.agentUserAlert = self.agentSystemDisabledMessage
                return
            }
            self.agentUserAlert = nil
            // Retry even if Agent is still the requested owner of an App fallback.
            self.applyBluetoothOwner(.agentDaemon, bleManager: bleManager, isLaunch: false)
        }
    }

    private struct LaunchctlResult {
        let ok: Bool
        let mergedOutput: String
    }

    nonisolated private static func runLaunchctlDetailed(_ args: [String]) -> LaunchctlResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            // Drain while launchctl is running: print-disabled can fill the pipe.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return LaunchctlResult(ok: process.terminationStatus == 0, mergedOutput: text)
        } catch {
            return LaunchctlResult(ok: false, mergedOutput: error.localizedDescription)
        }
    }

    /// 再次 load 时系统常提示「已加载」类信息，不当作致命错误。
    private func isBenignLaunchctlLoadMessage(_ message: String) -> Bool {
        let m = message.lowercased()
        if m.isEmpty { return false }
        if m.contains("already") { return true }
        if m.contains("repeated load") { return true }
        if m.contains("service already") { return true }
        return false
    }

}
