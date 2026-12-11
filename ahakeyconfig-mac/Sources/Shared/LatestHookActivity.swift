import Foundation

public struct LatestHookActivity: Codable, Equatable, Sendable {
    public let client: WS3TaskClient
    public let host: HookExecutionHost
    public let timestamp: TimeInterval
    public let stateValue: Int?

    public init(client: WS3TaskClient, host: HookExecutionHost, timestamp: TimeInterval, stateValue: Int? = nil) {
        self.client = client
        self.host = host
        self.timestamp = timestamp
        self.stateValue = stateValue
    }

    public var isTaskActive: Bool {
        guard let stateValue else { return false }
        return [0, 1, 2, 3, 7].contains(stateValue)
    }

    public var isTaskCompleted: Bool {
        guard let stateValue else { return false }
        return [5, 6, 8].contains(stateValue)
    }

    public var presentationClient: WS3TaskClient {
        switch host {
        case .orca: return .orca
        case .t3Code: return .t3Code
        case .lobeHub: return .lobeHub
        default: return client
        }
    }

    @discardableResult
    public static func record(request: [String: Any], directory: URL = AhaKeyPaths.applicationSupportDirectory,
                              host: HookExecutionHost? = nil, timestamp: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard let command = request["cmd"] as? String,
              ["state", "state_with_reset", "permission"].contains(command),
              let task = request["task"] as? [String: String],
              let metadata = WS3TaskMetadata(dictionary: task),
              let stateValue = request["value"] as? Int, (0...8).contains(stateValue),
              timestamp.isFinite, timestamp > 0 else { return false }
        let activity = LatestHookActivity(client: metadata.client,
            host: host ?? HookExecutionHost.capture(), timestamp: timestamp, stateValue: stateValue)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            if let current = load(directory: directory), current.timestamp > timestamp { return true }
            try JSONEncoder().encode(activity).write(to: url(directory: directory), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(directory: directory).path)
            if let integratedClient = StatusHookReceipts.Client(rawValue: activity.host.rawValue) {
                _ = StatusHookReceipts(directory: directory).eventRecorder(
                    client: integratedClient, executablePath: CommandLine.arguments[0], host: activity.host)()
            }
            return true
        } catch {
            return false
        }
    }

    public static func load(directory: URL = AhaKeyPaths.applicationSupportDirectory) -> LatestHookActivity? {
        guard let data = try? Data(contentsOf: url(directory: directory)),
              let activity = try? JSONDecoder().decode(LatestHookActivity.self, from: data),
              activity.timestamp.isFinite, activity.timestamp > 0 else { return nil }
        return activity
    }

    private static func url(directory: URL) -> URL {
        directory.appendingPathComponent("latest-hook-activity.json")
    }
}
