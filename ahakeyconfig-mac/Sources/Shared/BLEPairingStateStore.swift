import Darwin
import Foundation

public enum BLEPairingStatus: Equatable {
    case paired
    case forgotten
    case unknown
    case manualRequired
}

/// Shared by Studio and the Swift Agent. A binding is evidence for a known
/// CoreBluetooth target, while a pause remains durable until a verified manual connection.
public final class BLEPairingStateStore {
    private struct Payload: Codable, Equatable {
        var bindings: [String: String] = [:]
        var paused: Set<String> = []
    }

    private let fileURL: URL
    private var lockURL: URL { fileURL.appendingPathExtension("lock") }

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func production() -> BLEPairingStateStore {
        BLEPairingStateStore(fileURL: AhaKeyPaths.applicationSupportDirectory
            .appendingPathComponent("ble-pairing-state.json"))
    }

    public func status(for target: UUID, pairedAddresses: Set<String>?) -> BLEPairingStatus {
        let key = target.uuidString
        let payload = read()
        if payload.paused.contains(key) { return .manualRequired }
        guard let address = payload.bindings[key] else { return .unknown }
        guard let pairedAddresses else { return .unknown }
        return pairedAddresses.contains(address) ? .paired : .forgotten
    }

    public func binding(for target: UUID) -> String? {
        read().bindings[target.uuidString]
    }

    public func bind(_ target: UUID, to address: String) {
        update { $0.bindings[target.uuidString] = Self.normalizedAddress(address) }
    }

    public func pause(_ target: UUID) {
        update { _ = $0.paused.insert(target.uuidString) }
    }

    public func markVerified(_ target: UUID) {
        update { _ = $0.paused.remove(target.uuidString) }
    }

    public func boundAddresses() -> Set<String> {
        Set(read().bindings.values)
    }

    public static func normalizedAddress(_ address: String) -> String {
        address.replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func read() -> Payload {
        guard let data = try? Data(contentsOf: fileURL) else { return Payload() }
        return (try? JSONDecoder().decode(Payload.self, from: data)) ?? Payload()
    }

    private func update(_ body: (inout Payload) -> Void) {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { return }
        defer { flock(fd, LOCK_UN) }
        var payload = read()
        let previous = payload
        body(&payload)
        guard payload != previous, let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
