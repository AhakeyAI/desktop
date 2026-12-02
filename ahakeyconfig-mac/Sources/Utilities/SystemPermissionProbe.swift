import ApplicationServices
import AVFoundation
import CoreBluetooth
import Foundation
import Speech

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

    static func capture(nonce: String) -> Self {
        let microphone: Authorization
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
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
        return Self(nonce: nonce, executablePath: Bundle.main.executablePath ?? "",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "", microphone: microphone,
            bluetooth: bluetooth, speech: speech, inputMonitoring: CGPreflightListenEventAccess(),
            accessibility: AXIsProcessTrusted(), postEvents: CGPreflightPostEventAccess())
    }

    static func decode(_ data: Data, nonce: String, executable: URL, bundleIdentifier: String) -> Self? {
        guard data.count <= 16_384, let value = try? JSONDecoder().decode(Self.self, from: data),
              value.nonce == nonce, value.bundleIdentifier == bundleIdentifier,
              URL(fileURLWithPath: value.executablePath).standardizedFileURL.resolvingSymlinksInPath()
                == executable.standardizedFileURL.resolvingSymlinksInPath() else { return nil }
        return value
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
    private var lastRead: Date?
    private let read: @Sendable () async -> SystemPermissionSnapshot?
    private let store: (SystemPermissionSnapshot) -> Void

    init(read: @escaping @Sendable () async -> SystemPermissionSnapshot? = {
        await Task.detached(priority: .utility) { SystemPermissionProbe.readCurrentApplication() }.value
    }, store: @escaping (SystemPermissionSnapshot) -> Void = SystemPermissionStatusCache.store) {
        self.read = read
        self.store = store
    }

    @discardableResult
    func refresh(force: Bool = false) async -> SystemPermissionSnapshot? {
        if let inFlight { return await inFlight.value }
        if !force, let lastRead, Date().timeIntervalSince(lastRead) < 2 { return latest }
        let task = Task { await read() }
        inFlight = task
        isChecking = true
        let snapshot = await task.value
        inFlight = nil
        isChecking = false
        lastRead = Date()
        if let snapshot {
            store(snapshot)
            if latest != snapshot { latest = snapshot }
            lastFailure = nil
        } else {
            lastFailure = NSLocalizedString("暂未取得最新系统状态，请重新检查。", comment: "")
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
                        speech: NativeSpeechTranscriptionService, force: Bool = true) {
        Task { @MainActor in
            await SystemPermissionProbe.shared.refresh(force: force)
            ble.refreshBluetoothAuthorization()
            voice.refreshPermissions(onlyIfChanged: !force)
            speech.refreshPermissions(onlyIfChanged: !force)
        }
    }
}
