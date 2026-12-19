import Foundation

public struct HostIntegratedStatusHooks: LocalStatusHookConfiguration {
    private let file: ManagedStatusHookFile
    public var configurationURLs: [URL] { [file.url] }

    public init(client: StatusHookReceipts.Client, entryPath: String) throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "integration": "native-agent-hooks",
            "harness": client.rawValue,
        ], options: [.sortedKeys])
        let directory = AhaKeyPaths.applicationSupportDirectory.appendingPathComponent("host-integrations", isDirectory: true)
        file = ManagedStatusHookFile(url: directory.appendingPathComponent("\(client.rawValue).json"), contents: data)
    }

    public func isConfigured() -> Bool {
        (try? file.ownership()) == .owned
    }

    public func update(install: Bool) throws {
        if install { try file.install() }
        else { try file.uninstall() }
    }
}
