import Foundation

public struct DeepSeekHarnessStatusHooks: LocalStatusHookConfiguration {
    public enum Event: String, CaseIterable {
        case sessionStart = "SessionStart"
        case preToolUse = "PreToolUse"
        case postToolUse = "PostToolUse"
        case stop = "Stop"

        public var hookArgument: String { "DSH" + rawValue }
        public init?(hookArgument: String) {
            guard hookArgument.hasPrefix("DSH") else { return nil }
            self.init(rawValue: String(hookArgument.dropFirst("DSH".count)))
        }

        public func stateRequest(from data: Data) -> [String: Any]? {
            guard data.count <= 16 * 1024 * 1024,
                  let payload = try? JSONDecoder().decode(Payload.self, from: data),
                  WS3TaskMetadata(client: .deepSeekHarness, session: payload.session_id, event: hookArgument) != nil
            else { return nil }
            let value: Int
            switch self {
            case .sessionStart: value = 4
            case .preToolUse: value = 3
            case .postToolUse: value = 7
            case .stop: value = 5
            }
            return ["cmd": "state", "value": value,
                "task": ["client": WS3TaskClient.deepSeekHarness.rawValue,
                    "session": payload.session_id, "event": hookArgument]]
        }

        private struct Payload: Decodable { let session_id: String }
    }

    public enum Failure: Error { case invalidEntry, conflictingConfiguration, configurationChanged }

    private let hookFile: ManagedStatusHookFile
    private let managedBlock: String
    private let profilePatchURLs: [URL]
    public var configurationURLs: [URL] { [hookFile.url] + profilePatchURLs }

    public init(home: URL, entryPath: String) throws {
        let executable = try StatusHookScript.shellLiteral(entryPath)
        let directory = home.appendingPathComponent(".dsh/ahakey-studio-status", isDirectory: true)
        let hookURL = directory.appendingPathComponent("hooks.json")
        managedBlock = """
            # BEGIN AHAKEY STUDIO STATUS
            - id: ahakey-studio-status
              name: "@deepseek-ai/dsh-hooks-claude-code"
              config:
                configPath: "\(hookURL.path)"
            # END AHAKEY STUDIO STATUS
            """
        let hooks: [String: Any] = [
            "hooks": Dictionary(uniqueKeysWithValues: Event.allCases.map { event in
                (event.rawValue, [["hooks": [["type": "command", "command": "\(executable) hook \(event.hookArgument)", "timeout": 5]]]])
            }),
        ]
        let data = try JSONSerialization.data(withJSONObject: hooks, options: [.prettyPrinted, .sortedKeys])
        hookFile = ManagedStatusHookFile(url: hookURL, contents: data)
        let profiles = directory.deletingLastPathComponent().appendingPathComponent("profiles", isDirectory: true)
        let existing = (try? FileManager.default.contentsOfDirectory(at: profiles, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        let patches = existing.filter {
            $0.hasDirectoryPath && FileManager.default.fileExists(atPath: $0.appendingPathComponent("cordis.patch.yml").path)
        }.map { $0.appendingPathComponent("cordis.patch.yml") }
        profilePatchURLs = patches.isEmpty ? [profiles.appendingPathComponent("default/cordis.patch.yml")] : patches
    }

    public func isConfigured() -> Bool {
        guard (try? hookFile.ownership()) == .owned else { return false }
        return profilePatchURLs.allSatisfy { patch in
            guard let text = try? String(contentsOf: patch, encoding: .utf8) else { return false }
            return text.contains(managedBlock)
        }
    }

    public func update(install: Bool) throws {
        if install {
            try hookFile.install()
            for patch in profilePatchURLs { try updatePatch(patch, install: true) }
        } else {
            for patch in profilePatchURLs { try updatePatch(patch, install: false) }
            try hookFile.uninstall()
        }
    }

    private func updatePatch(_ url: URL, install: Bool) throws {
        let original = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if original.contains("ahakey-studio-status"), !original.contains(managedBlock) {
            throw Failure.conflictingConfiguration
        }
        let next: String
        if install {
            if original.contains(managedBlock) { return }
            let trimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "[]" {
                next = managedBlock + "\n"
            } else {
                next = original + (original.hasSuffix("\n") ? "" : "\n") + managedBlock + "\n"
            }
        } else {
            guard original.contains(managedBlock) else { return }
            next = original.replacingOccurrences(of: managedBlock, with: "")
        }
        let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        guard current == original else { throw Failure.configurationChanged }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try next.write(to: url, atomically: true, encoding: .utf8)
    }
}
