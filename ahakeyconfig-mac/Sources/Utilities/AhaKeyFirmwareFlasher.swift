import CryptoKit
import Foundation
import AhaKeyConfigShared

// Keep existing App call sites and test imports while release tooling shares
// the identical HEX parser and CH582 address limits.
typealias FirmwareImageDescriptor = AhaKeyConfigShared.FirmwareImageDescriptor
typealias FirmwareImageValidationError = AhaKeyConfigShared.FirmwareImageValidationError
typealias FirmwareImageValidator = AhaKeyConfigShared.FirmwareImageValidator

enum FirmwareImageStager {
    static func stage(_ firmware: FirmwareImageDescriptor) throws -> URL {
        guard let data = try? Data(contentsOf: firmware.url, options: [.mappedIfSafe]) else {
            throw FirmwareImageValidationError.unreadable
        }
        let revalidated = try FirmwareImageValidator.validate(
            data: data,
            sourceURL: firmware.url,
            isBundled: firmware.isBundled
        )
        guard revalidated.sha256 == firmware.sha256 else {
            throw FirmwareFlasherError.firmwareChanged
        }

        let stagedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AhaKeyStudio-Firmware-\(UUID().uuidString)")
            .appendingPathExtension("hex")
        do {
            try data.write(to: stagedURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o400],
                ofItemAtPath: stagedURL.path
            )
            return stagedURL
        } catch {
            try? FileManager.default.removeItem(at: stagedURL)
            throw FirmwareFlasherError.stagingFailed(error.localizedDescription)
        }
    }
}

enum AhaKeyFirmwareFlasherResources {
    static let bundledFirmwareFileName = "AhaKey-X1-firmware-eternal-dev-5a84c2a-1.4.6.hex"
    static let bundledFirmwareSHA256 = "f7df11438263aadedb5ad2c05e6f7162c66afc3d36193fac87d7399a7f25976e"
}

enum FirmwareISPWait {
    static let timeoutSeconds: TimeInterval = 180
}

/// DataFlash is separate from CH582 CodeFlash. Never fall back to clearing it
/// after a preserve-upgrade failure; a new explicit confirmation is required.
enum FirmwareFlashPolicy: String, CaseIterable, Identifiable {
    case preserveDataFlash
    case eraseDataFlash

    var id: String { rawValue }
    var title: String {
        switch self {
        case .preserveDataFlash: return NSLocalizedString("保留配置升级", comment: "")
        case .eraseDataFlash: return NSLocalizedString("清空配置刷写", comment: "")
        }
    }
    var explanation: String {
        switch self {
        case .preserveDataFlash:
            return NSLocalizedString("仅重写程序，不主动擦除 DataFlash。配置是否兼容由目标固件决定；升级前仍请备份。", comment: "")
        case .eraseDataFlash:
            return NSLocalizedString("清空程序及 DataFlash，包括键盘配置与蓝牙绑定。仅在明确需要重置或固件要求时使用。", comment: "")
        }
    }
}

enum FirmwareFlashPhase: Equatable {
    case idle
    case validating
    case ready
    case waitingForDevice
    case erasingDataFlash
    case erasingCodeFlash
    case flashing
    case awaitingRuntimeVerification
    case verifyingRuntime
    case success
    case cancelled
    case failed(String)

    var title: String {
        switch self {
        case .idle: return NSLocalizedString("准备烧录器", comment: "")
        case .validating: return NSLocalizedString("正在校验固件", comment: "")
        case .ready: return NSLocalizedString("固件已校验，可以开始", comment: "")
        case .waitingForDevice: return NSLocalizedString("等待 CH582 USB ISP", comment: "")
        case .erasingDataFlash: return NSLocalizedString("正在清空 DataFlash", comment: "")
        case .erasingCodeFlash: return NSLocalizedString("正在清空 CodeFlash", comment: "")
        case .flashing: return NSLocalizedString("正在写入、校验并复位", comment: "")
        case .awaitingRuntimeVerification: return NSLocalizedString("写入校验通过，待重连确认", comment: "")
        case .verifyingRuntime: return NSLocalizedString("正在核对新固件连接", comment: "")
        case .success: return NSLocalizedString("升级验证通过", comment: "")
        case .cancelled: return NSLocalizedString("已取消，未执行擦除", comment: "")
        case .failed: return NSLocalizedString("烧录失败", comment: "")
        }
    }

    var isBusy: Bool {
        switch self {
        case .validating, .waitingForDevice, .erasingDataFlash, .erasingCodeFlash, .flashing, .verifyingRuntime:
            return true
        default:
            return false
        }
    }

    var canCancelSafely: Bool {
        self == .validating || self == .waitingForDevice
    }

    var canStartAttempt: Bool {
        switch self {
        case .ready, .failed, .cancelled: return true
        default: return false
        }
    }

    var startButtonTitle: String {
        switch self {
        case .failed, .cancelled: return NSLocalizedString("重试烧录", comment: "")
        default: return NSLocalizedString("开始等待设备", comment: "")
        }
    }

    var isDestructive: Bool {
        self == .erasingDataFlash || self == .erasingCodeFlash || self == .flashing
    }

    var progress: Double? {
        switch self {
        case .idle: return 0
        case .validating: return nil
        case .ready: return 0
        case .waitingForDevice: return nil
        case .erasingDataFlash: return 0.2
        case .erasingCodeFlash: return 0.45
        case .flashing: return 0.7
        case .awaitingRuntimeVerification: return 0.9
        case .verifyingRuntime: return nil
        case .success: return 1
        case .cancelled, .failed: return 0
        }
    }
}

final class FirmwareFlashActivity {
    static let shared = FirmwareFlashActivity()
    var preventsApplicationTermination = false
    private init() {}
}

struct WCHISPCommandResult: Sendable {
    let status: Int32
    let output: String
}

private final class ProcessOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func string() -> String {
        lock.lock()
        let snapshot = data
        lock.unlock()
        return String(data: snapshot, encoding: .utf8) ?? ""
    }
}

actor WCHISPProcessRunner {
    private var activeProcess: Process?
    private let readOutput: @Sendable (FileHandle) -> Data

    init(readOutput: @escaping @Sendable (FileHandle) -> Data = { $0.availableData }) {
        self.readOutput = readOutput
    }

    func run(executable: URL, arguments: [String]) async throws -> WCHISPCommandResult {
        try Task.checkCancellation()

        let process = Process()
        let outputPipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        let outputBuffer = ProcessOutputBuffer()
        let readOutput = self.readOutput
        activeProcess = process
        defer { activeProcess = nil }

        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try process.run()
                        // One reader owns the pipe. Process exit alone cannot
                        // prove that an in-flight output read has been consumed.
                        // Drain concurrently so output larger than the pipe
                        // capacity cannot block the child before it exits.
                        let drained = DispatchGroup()
                        drained.enter()
                        DispatchQueue.global(qos: .userInitiated).async {
                            defer { drained.leave() }
                            while true {
                                let chunk = readOutput(outputPipe.fileHandleForReading)
                                if chunk.isEmpty { break }
                                outputBuffer.append(chunk)
                            }
                        }
                        process.waitUntilExit()
                        drained.wait()
                        continuation.resume(returning: WCHISPCommandResult(
                            status: process.terminationStatus,
                            output: outputBuffer.string()
                        ))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            Task { await self.cancel() }
        }

        try Task.checkCancellation()
        return result
    }

    func cancel() {
        guard let activeProcess, activeProcess.isRunning else { return }
        activeProcess.terminate()
    }
}

enum FirmwareFlasherError: LocalizedError, Equatable {
    case resourceMissing(String)
    case bundledFirmwareIntegrity(expected: String, actual: String)
    case deviceTimeout
    case wrongChip(String)
    case commandFailed(step: String, status: Int32, output: String)
    case interruptedAfterErase
    case firmwareChanged
    case stagingFailed(String)

    var errorDescription: String? {
        switch self {
        case .resourceMissing(let name):
            return String(format: NSLocalizedString("应用包缺少烧录资源：%@。请重新安装完整版本。", comment: ""), name)
        case .bundledFirmwareIntegrity(let expected, let actual):
            return String(format: NSLocalizedString("内置固件校验失败。期望 %@，实际 %@。", comment: ""), expected, actual)
        case .deviceTimeout:
            return NSLocalizedString("180 秒内未检测到 CH582 ISP。请检查 USB 数据线，并按此设备的烧录准备步骤重新操作。", comment: "")
        case .wrongChip(let output):
            return String(format: NSLocalizedString("检测到的目标不是 CH582，已在擦除前停止。\n%@", comment: ""), output)
        case .commandFailed(let step, let status, let output):
            let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return String(format: NSLocalizedString("%@失败（退出码 %d）。%@", comment: ""), step, status, detail.isEmpty ? "" : "\n\(detail)")
        case .interruptedAfterErase:
            return NSLocalizedString("烧录在擦除开始后中断。设备可能没有可运行固件，请保持 USB ISP 连接并重新烧录。", comment: "")
        case .firmwareChanged:
            return NSLocalizedString("所选固件在校验后发生了变化，已在访问设备前停止。请重新选择并确认 SHA-256。", comment: "")
        case .stagingFailed(let detail):
            return String(format: NSLocalizedString("无法准备安全的固件临时副本：%@", comment: ""), detail)
        }
    }
}

@MainActor
final class AhaKeyFirmwareFlasher: ObservableObject {
    @Published private(set) var selectedFirmware: FirmwareImageDescriptor?
    @Published private(set) var phase: FirmwareFlashPhase = .idle
    @Published private(set) var chipInfo = ""
    @Published private(set) var logLines: [String] = []
    @Published private(set) var hasStartedDestructiveOperation = false
    @Published private(set) var selectedCatalogCandidate: FirmwareInstallCandidate?
    var expectedCatalogKey: String? { selectedCatalogCandidate?.entry.key }
    @Published private(set) var runtimeVerificationMessage: String?

    private let bundle: Bundle
    private let validateImage: @Sendable (URL, Bool) async throws -> FirmwareImageDescriptor
    private let processRunner = WCHISPProcessRunner()
    private(set) var validationTask: Task<Void, Never>?
    private var validationID: UUID?
    private(set) var flashTask: Task<Void, Never>?
    @Published private(set) var isAttemptRunning = false
    private let deviceWaitTimeout: TimeInterval
    private var systemActivity: NSObjectProtocol?

    init(bundle: Bundle = .main,
         validateImage: @escaping @Sendable (URL, Bool) async throws -> FirmwareImageDescriptor = { url, isBundled in
             try await Task.detached(priority: .userInitiated) {
                 try FirmwareImageValidator.validate(url: url, isBundled: isBundled)
             }.value
         }, deviceWaitTimeout: TimeInterval = FirmwareISPWait.timeoutSeconds) {
        self.bundle = bundle
        self.validateImage = validateImage
        self.deviceWaitTimeout = deviceWaitTimeout
    }

    deinit {
        validationTask?.cancel()
        flashTask?.cancel()
        let runner = processRunner
        Task { await runner.cancel() }
        if let systemActivity {
            ProcessInfo.processInfo.endActivity(systemActivity)
        }
        FirmwareFlashActivity.shared.preventsApplicationTermination = false
    }

    func loadBundledFirmwareIfNeeded() {
        guard selectedFirmware == nil, !phase.isBusy else { return }
        selectBundledFirmware()
    }

    func selectBundledFirmware() {
        guard let url = bundle.url(
            forResource: AhaKeyFirmwareFlasherResources.bundledFirmwareFileName,
            withExtension: nil,
            subdirectory: "FirmwareFlasher/firmware"
        ) else {
            fail(FirmwareFlasherError.resourceMissing(AhaKeyFirmwareFlasherResources.bundledFirmwareFileName))
            return
        }
        validateFirmware(at: url, isBundled: true)
    }

    func selectCustomFirmware(at url: URL, match: ((FirmwareImageDescriptor) -> FirmwareInstallCandidate?)? = nil) {
        validateFirmware(at: url, isBundled: false, match: match)
    }

    func selectCatalogFirmware(at url: URL, candidate: FirmwareInstallCandidate) {
        guard candidate.canInstall else { return }
        validateFirmware(at: url, isBundled: false, candidate: candidate)
    }

    func verifyRuntime(ble: AhaKeyBLEManager, session: StudioInspectorSession) async {
        guard phase == .awaitingRuntimeVerification else { return }
        transition(to: .verifyingRuntime)
        do {
            let actualKey = try await session.withConnection { context in
                let profile = try await ble.readFirmwareCapabilityProfile(forceStatusReadback: true)
                try session.validate(context)
                switch profile.identity {
                case .knownWS2Catalog: return FirmwareCapabilityProfile.ws2CatalogKey as String?
                case .verifiedCatalog(let key, _): return key
                case .unknown(let key): return key
                case .legacy: return nil
                }
            }
            let result = FirmwarePostFlashVerification.evaluate(expectedKey: expectedCatalogKey, actualKey: actualKey,
                hasValidStatus: true, sameConnection: true)
            switch result {
            case .verified:
                runtimeVerificationMessage = NSLocalizedString("新固件已重新连接，设备状态及版本标识与目标一致。", comment: "")
                transition(to: .success)
            case .missingExpectedIdentity:
                runtimeVerificationMessage = NSLocalizedString("已读到设备，但此 HEX 没有可信目录中的预期版本标识，无法确认完整升级结果。", comment: "")
                transition(to: .awaitingRuntimeVerification)
            default:
                runtimeVerificationMessage = NSLocalizedString("设备版本与预期不一致，尚未确认升级成功。请核对所选固件和连接的键盘。", comment: "")
                transition(to: .awaitingRuntimeVerification)
            }
        } catch {
            runtimeVerificationMessage = String(format: NSLocalizedString("暂未完成新固件连接核验：%@", comment: ""), KeyboardSettingsFeedback.message(for: error))
            transition(to: .awaitingRuntimeVerification)
        }
    }

    var canStartFlashing: Bool {
        !isAttemptRunning && flashTask == nil && selectedFirmware != nil && phase.canStartAttempt
    }

    func startFlashing(policy: FirmwareFlashPolicy = .preserveDataFlash,
                       hardware: FirmwareFlashingPreparation.Hardware? = nil) {
        guard canStartFlashing, let firmware = selectedFirmware else { return }
        chipInfo = ""
        hasStartedDestructiveOperation = false
        logLines.removeAll(keepingCapacity: true)
        appendLog(String(format: NSLocalizedString("固件：%@", comment: ""), firmware.fileName))
        appendLog(String(format: NSLocalizedString("SHA-256：%@", comment: ""), firmware.sha256))
        appendLog(NSLocalizedString("目标芯片：CH582M", comment: ""))
        appendLog("烧录方式：\(policy.title)")
        // Lock the selected file and catalog identity before staging yields.
        isAttemptRunning = true
        transition(to: .validating)

        flashTask = Task { [weak self] in
            await self?.performFlash(firmware: firmware, policy: policy, hardware: hardware)
        }
    }

    func cancelSafely() {
        guard phase.canCancelSafely else { return }
        validationID = nil
        validationTask?.cancel()
        validationTask = nil
        flashTask?.cancel()
        transition(to: .cancelled)
        appendLog(NSLocalizedString("用户已取消；尚未执行擦除。", comment: ""))
        // Keep the attempt handle until its cancellation and process cleanup finish.
    }

    private func validateFirmware(at url: URL, isBundled: Bool, candidate: FirmwareInstallCandidate? = nil,
        match: ((FirmwareImageDescriptor) -> FirmwareInstallCandidate?)? = nil) {
        guard !phase.isBusy, flashTask == nil else { return }
        validationTask?.cancel()
        let id = UUID()
        validationID = id
        transition(to: .validating)
        selectedFirmware = nil
        selectedCatalogCandidate = nil
        runtimeVerificationMessage = nil
        chipInfo = ""
        hasStartedDestructiveOperation = false

        validationTask = Task { [weak self] in
            do {
                guard let validateImage = self?.validateImage else { return }
                let descriptor = try await validateImage(url, isBundled)
                try Task.checkCancellation()
                guard let self, self.validationID == id else { return }

                let candidate = candidate ?? match?(descriptor)
                if let candidate {
                    guard candidate.canInstall, let artifact = candidate.entry.artifact,
                          descriptor.sha256 == artifact.sha256, descriptor.byteCount == artifact.byteCount else {
                        throw FirmwareArtifactVerification.Failure.wrongDigest
                    }
                }

                if isBundled, descriptor.sha256 != AhaKeyFirmwareFlasherResources.bundledFirmwareSHA256 {
                    throw FirmwareFlasherError.bundledFirmwareIntegrity(
                        expected: AhaKeyFirmwareFlasherResources.bundledFirmwareSHA256,
                        actual: descriptor.sha256
                    )
                }

                _ = try self.resolveToolURL()
                self.selectedFirmware = descriptor
                self.selectedCatalogCandidate = candidate
                self.transition(to: .ready)
                self.logLines = [String(format: NSLocalizedString("固件校验通过：%@", comment: ""), descriptor.fileName)]
            } catch is CancellationError {
                guard let self, self.validationID == id else { return }
                self.transition(to: .cancelled)
            } catch {
                guard let self, self.validationID == id else { return }
                self.fail(error)
            }
            if self?.validationID == id {
                self?.validationID = nil
                self?.validationTask = nil
            }
        }
    }

    private func performFlash(firmware: FirmwareImageDescriptor, policy: FirmwareFlashPolicy,
                              hardware: FirmwareFlashingPreparation.Hardware?) async {
        var stagedFirmwareURL: URL?
        systemActivity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .idleSystemSleepDisabled],
            reason: "AhaKey X1 firmware flashing"
        )
        defer {
            if let systemActivity {
                ProcessInfo.processInfo.endActivity(systemActivity)
                self.systemActivity = nil
            }
            if let stagedFirmwareURL {
                try? FileManager.default.removeItem(at: stagedFirmwareURL)
            }
            flashTask = nil
            isAttemptRunning = false
        }

        do {
            try Task.checkCancellation()
            let flashImageURL = try await Task.detached(priority: .userInitiated) {
                try FirmwareImageStager.stage(firmware)
            }.value
            stagedFirmwareURL = flashImageURL
            try Task.checkCancellation()
            appendLog(NSLocalizedString("已创建并锁定校验后的固件临时副本。", comment: ""))

            let toolURL = try resolveToolURL()
            transition(to: .waitingForDevice)
            if let hardware {
                appendLog(String(format: NSLocalizedString("等待 USB ISP（%@）：%@", comment: ""), hardware.rawValue, hardware.usbInstruction))
            } else {
                appendLog(NSLocalizedString("等待 USB ISP：请按此设备的烧录准备步骤接入 USB。", comment: ""))
            }

            let info = try await waitForCH582(toolURL: toolURL)
            chipInfo = info.trimmingCharacters(in: .whitespacesAndNewlines)
            appendLog(NSLocalizedString("已检测到 CH582。", comment: ""))
            appendProcessOutput(info)

            try Task.checkCancellation()
            hasStartedDestructiveOperation = true
            if policy == .eraseDataFlash {
                transition(to: .erasingDataFlash)
                appendLog(NSLocalizedString("开始清空 DataFlash；从现在起请勿拔线或退出 App。", comment: ""))
                try await runRequired(
                    toolURL: toolURL,
                    arguments: ["--usb", "eeprom", "erase"],
                    step: NSLocalizedString("清空 DataFlash", comment: "")
                )
            } else {
                appendLog("保留 DataFlash：不执行配置擦除。目标固件的兼容与迁移结果待重连核对。")
            }

            transition(to: .erasingCodeFlash)
            appendLog(NSLocalizedString("开始清空全部 CodeFlash。", comment: ""))
            try await runRequired(
                toolURL: toolURL,
                arguments: ["--usb", "erase"],
                step: NSLocalizedString("清空 CodeFlash", comment: "")
            )

            transition(to: .flashing)
            appendLog(NSLocalizedString("开始写入、校验并复位运行。", comment: ""))
            try await runRequired(
                toolURL: toolURL,
                arguments: ["--usb", "flash", "--no-erase", flashImageURL.path],
                step: NSLocalizedString("写入与校验", comment: "")
            )

            transition(to: .awaitingRuntimeVerification)
            runtimeVerificationMessage = NSLocalizedString("请拔掉 USB 并松开按键，再正常无线开机；重新连接核验后才能确认完整结果。", comment: "")
            appendLog("写入和代码校验通过；新固件连接尚未确认。")
        } catch is CancellationError {
            if hasStartedDestructiveOperation {
                fail(FirmwareFlasherError.interruptedAfterErase)
            } else {
                transition(to: .cancelled)
                appendLog(NSLocalizedString("用户已取消；尚未执行擦除。", comment: ""))
            }
        } catch {
            fail(error)
        }
    }

    private func waitForCH582(toolURL: URL) async throws -> String {
        let deadline = ContinuousClock.now.advanced(by: .seconds(deviceWaitTimeout))
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let result = try await processRunner.run(
                executable: toolURL,
                arguments: ["--usb", "info", "--chip", "CH582"]
            )
            if result.status == 0 {
                guard result.output.localizedCaseInsensitiveContains("CH582") else {
                    throw FirmwareFlasherError.wrongChip(result.output)
                }
                return result.output
            }
            if result.output.contains("Chip:"), !result.output.localizedCaseInsensitiveContains("CH582") {
                throw FirmwareFlasherError.wrongChip(result.output)
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw FirmwareFlasherError.deviceTimeout
    }

    private func runRequired(toolURL: URL, arguments: [String], step: String) async throws {
        let result = try await processRunner.run(executable: toolURL, arguments: arguments)
        appendProcessOutput(result.output)
        guard result.status == 0 else {
            throw FirmwareFlasherError.commandFailed(
                step: step,
                status: result.status,
                output: result.output
            )
        }
    }

    private func resolveToolURL() throws -> URL {
        #if arch(arm64)
        let architecture = "arm64"
        #elseif arch(x86_64)
        let architecture = "x86_64"
        #else
        throw FirmwareFlasherError.resourceMissing(NSLocalizedString("当前 Mac 架构对应的 wchisp", comment: ""))
        #endif

        guard let resourceURL = bundle.resourceURL else {
            throw FirmwareFlasherError.resourceMissing("Contents/Resources")
        }
        let toolURL = resourceURL
            .appendingPathComponent("FirmwareFlasher/tools", isDirectory: true)
            .appendingPathComponent(architecture, isDirectory: true)
            .appendingPathComponent("wchisp", isDirectory: false)
        guard FileManager.default.isExecutableFile(atPath: toolURL.path) else {
            throw FirmwareFlasherError.resourceMissing("FirmwareFlasher/tools/\(architecture)/wchisp")
        }
        return toolURL
    }

    private func transition(to newPhase: FirmwareFlashPhase) {
        phase = newPhase
        FirmwareFlashActivity.shared.preventsApplicationTermination = newPhase.isDestructive
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        transition(to: .failed(message))
        appendLog(String(format: NSLocalizedString("错误：%@", comment: ""), message))
        if hasStartedDestructiveOperation {
            appendLog(NSLocalizedString("恢复建议：保持 USB ISP 连接，确认固件有效后重新执行全量烧录。", comment: ""))
        }
    }

    private func appendProcessOutput(_ output: String) {
        output.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .forEach(appendLog)
    }

    private func appendLog(_ line: String) {
        logLines.append(line)
        if logLines.count > 250 {
            logLines.removeFirst(logLines.count - 250)
        }
    }
}
