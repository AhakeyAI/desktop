import ApplicationServices
import AVFoundation
import CoreBluetooth
import Foundation
import Speech

enum PermissionGrantEvidence {
    static func isGranted(system: Bool, settings: Bool?) -> Bool {
        system || settings == true
    }
}

/// A fresh process of the same app reads permission APIs without requesting access,
/// starting Bluetooth, recording audio, or booting SwiftUI/AppDelegate.
struct SystemPermissionSnapshot: Codable, Equatable, Sendable {
    enum Authorization: String, Codable, Sendable { case authorized, denied, restricted, notDetermined }
    let nonce: String
    let executablePath: String
    let bundleIdentifier: String
    let microphone: Authorization
    let bluetooth: Authorization
    let speech: Authorization
    let inputMonitoring: Bool
    let accessibility: Bool
    let postEvents: Bool
    var inputMonitoringSwitch: Bool?

    static func capture(nonce: String) -> Self {
        let microphone: Authorization
        switch MicrophonePermissionPolicy.currentStatus() {
        case .authorized: microphone = .authorized
        case .denied: microphone = .denied
        case .restricted: microphone = .restricted
        default: microphone = .notDetermined
        }
        let bluetooth: Authorization
        switch CBManager.authorization {
        case .allowedAlways: bluetooth = .authorized
        case .denied: bluetooth = .denied
        case .restricted: bluetooth = .restricted
        default: bluetooth = .notDetermined
        }
        let speech: Authorization
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: speech = .authorized
        case .denied: speech = .denied
        case .restricted: speech = .restricted
        default: speech = .notDetermined
        }
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
        let settingsInput = SystemSettingsInputMonitoringReader.readCurrentApplicationState(
            appName: appName, kind: .inputMonitoring)
        let settingsAccessibility = SystemSettingsInputMonitoringReader.readCurrentApplicationState(
            appName: appName, kind: .accessibility)
        let inputMonitoring = CGPreflightListenEventAccess()
        let accessibility = PermissionGrantEvidence.isGranted(
            system: AXIsProcessTrusted(), settings: settingsAccessibility)
        return Self(nonce: nonce, executablePath: Bundle.main.executablePath ?? "",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "", microphone: microphone,
            bluetooth: bluetooth, speech: speech, inputMonitoring: inputMonitoring,
            accessibility: accessibility, postEvents: CGPreflightPostEventAccess(), inputMonitoringSwitch: settingsInput)
    }

    static func decode(_ data: Data, nonce: String, executable: URL, bundleIdentifier: String) -> Self? {
        guard data.count <= 16_384, let value = try? JSONDecoder().decode(Self.self, from: data),
              value.nonce == nonce, value.bundleIdentifier == bundleIdentifier,
              URL(fileURLWithPath: value.executablePath).standardizedFileURL.resolvingSymlinksInPath()
                == executable.standardizedFileURL.resolvingSymlinksInPath() else { return nil }
        return value
    }

    func hasSamePermissions(as other: Self) -> Bool {
        executablePath == other.executablePath && bundleIdentifier == other.bundleIdentifier &&
        microphone == other.microphone && bluetooth == other.bluetooth && speech == other.speech &&
        inputMonitoring == other.inputMonitoring && inputMonitoringSwitch == other.inputMonitoringSwitch &&
        accessibility == other.accessibility && postEvents == other.postEvents
    }
}

enum SystemPermissionStatusCache {
    private static let lock = NSLock()
    private static var value: SystemPermissionSnapshot?
    static var latest: SystemPermissionSnapshot? {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    static func store(_ snapshot: SystemPermissionSnapshot) {
        lock.lock(); defer { lock.unlock() }
        value = snapshot
    }
}

@MainActor
final class SystemPermissionProbe: ObservableObject {
    static let shared = SystemPermissionProbe()
    @Published private(set) var latest: SystemPermissionSnapshot?
    @Published private(set) var isChecking = false
    @Published private(set) var lastFailure: String?
    private var inFlight: Task<SystemPermissionSnapshot?, Never>?
    private var inFlightID: UUID?
    private var lastRead: Date?
    private let read: @Sendable () async -> SystemPermissionSnapshot?
    private let store: (SystemPermissionSnapshot) -> Void
    private let now: () -> Date

    init(read: @escaping @Sendable () async -> SystemPermissionSnapshot? = {
        await Task.detached(priority: .utility) { SystemPermissionProbe.readCurrentApplication() }.value
    }, store: @escaping (SystemPermissionSnapshot) -> Void = SystemPermissionStatusCache.store,
         now: @escaping () -> Date = Date.init) {
        self.read = read
        self.store = store
        self.now = now
    }

    @discardableResult
    func refresh(force: Bool = false, afterPendingRead: Bool = false) async -> SystemPermissionSnapshot? {
        if let pending = inFlight {
            let pendingID = inFlightID
            let result = await pending.value
            guard afterPendingRead else { return result }
            // A request or manual check must not reuse a sample started before
            // the user changed authorization. Superseded reads cannot publish.
            if inFlightID == pendingID {
                inFlight = nil
                inFlightID = nil
            } else if inFlight != nil {
                return await refresh(force: true)
            }
        }
        if !force, let lastRead, now().timeIntervalSince(lastRead) < 2 { return latest }
        let ticket = UUID()
        let task = Task { await read() }
        inFlight = task
        inFlightID = ticket
        if force { isChecking = true }
        let snapshot = await task.value
        guard inFlightID == ticket else { return snapshot }
        inFlight = nil
        inFlightID = nil
        if isChecking { isChecking = false }
        lastRead = now()
        if let snapshot {
            store(snapshot)
            if latest?.hasSamePermissions(as: snapshot) != true { latest = snapshot }
            if lastFailure != nil { lastFailure = nil }
        } else {
            let message = NSLocalizedString("暂未取得最新系统状态，请重新检查。", comment: "")
            if lastFailure != message { lastFailure = message }
        }
        // A failed check is never evidence of a new grant or revocation.
        return snapshot
    }

    nonisolated private static func readCurrentApplication() -> SystemPermissionSnapshot? {
        guard let executable = Bundle.main.executableURL, Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        let nonce = UUID().uuidString
        let process = Process(), output = Pipe(), finished = DispatchSemaphore(value: 0)
        process.executableURL = executable
        process.arguments = ["--permission-status-json", nonce]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        guard finished.wait(timeout: .now() + 3) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return SystemPermissionSnapshot.decode(data, nonce: nonce, executable: executable,
                                               bundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    }
}

@MainActor
enum PermissionPanelRefresh {
    static func refresh(ble: AhaKeyBLEManager, voice: VoiceRelayService,
                        speech: NativeSpeechTranscriptionService, force: Bool = true,
                        userInitiated: Bool = false) {
        Task { @MainActor in
            await perform(ble: ble, voice: voice, speech: speech, force: force, userInitiated: userInitiated)
        }
    }

    @discardableResult
    static func perform(ble: AhaKeyBLEManager, voice: VoiceRelayService,
                        speech: NativeSpeechTranscriptionService, force: Bool = true,
                        userInitiated: Bool = false) async -> Bool {
        let snapshot = await SystemPermissionProbe.shared.refresh(force: force, afterPendingRead: userInitiated)
        ble.refreshBluetoothAuthorization()
        voice.refreshPermissions(onlyIfChanged: !userInitiated)
        speech.refreshPermissions(onlyIfChanged: !userInitiated)
        return snapshot != nil
    }
}
