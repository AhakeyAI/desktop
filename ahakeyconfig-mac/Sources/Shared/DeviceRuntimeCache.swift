import Foundation

public struct ConfirmedDeviceSnapshot: Codable, Equatable, Sendable {
    public let sessionID: UUID
    public let deviceUUID: UUID
    public let deviceName: String?
    public let battery: Int?
    public let switchState: Int?
    public let workMode: Int?
    public let lightMode: Int?
    public let confirmedAt: TimeInterval

    public init(sessionID: UUID, deviceUUID: UUID, deviceName: String?, battery: Int?, switchState: Int?,
                workMode: Int?, lightMode: Int?, confirmedAt: TimeInterval) {
        self.sessionID = sessionID
        self.deviceUUID = deviceUUID
        self.deviceName = deviceName
        self.battery = battery
        self.switchState = switchState
        self.workMode = workMode
        self.lightMode = lightMode
        self.confirmedAt = confirmedAt
    }

    public func isFresh(at now: TimeInterval, within interval: TimeInterval = 5) -> Bool {
        confirmedAt > 0 && now >= confirmedAt && now - confirmedAt < interval
    }
}

public enum LastConfirmedDeviceStore {
    public static let productionURL = AhaKeyPaths.applicationSupportDirectory
        .appendingPathComponent("last-confirmed-device.json")

    public static func load(url: URL = productionURL) -> ConfirmedDeviceSnapshot? {
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(ConfirmedDeviceSnapshot.self, from: data),
              snapshot.confirmedAt.isFinite, snapshot.confirmedAt > 0,
              snapshot.battery.map({ (0...100).contains($0) }) ?? true,
              snapshot.switchState.map({ (0...1).contains($0) }) ?? true,
              snapshot.workMode.map({ (0..<4).contains($0) }) ?? true else { return nil }
        return snapshot
    }

    @discardableResult
    public static func record(_ snapshot: ConfirmedDeviceSnapshot, url: URL = productionURL) -> Bool {
        if let current = load(url: url) {
            if current.confirmedAt > snapshot.confirmedAt { return false }
            if current.sessionID == snapshot.sessionID,
               current.deviceUUID == snapshot.deviceUUID,
               current.deviceName == snapshot.deviceName,
               current.battery == snapshot.battery,
               current.switchState == snapshot.switchState,
               current.workMode == snapshot.workMode,
               current.lightMode == snapshot.lightMode,
               snapshot.confirmedAt - current.confirmedAt < 30 { return false }
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }
}

public enum ConnectionYieldPolicy {
    public static let readinessTimeout: TimeInterval = 15
    public static let retryCooldown: TimeInterval = 30

    public static func shouldAttempt(now: TimeInterval, yieldUntil: TimeInterval?) -> Bool {
        guard let yieldUntil else { return true }
        return now >= yieldUntil
    }

    public static func shouldYield(sessionID: UUID, currentSessionID: UUID?, hasValidStatus: Bool,
                                   editingInProgress: Bool = false) -> Bool {
        !editingInProgress && sessionID == currentSessionID && !hasValidStatus
    }
}
