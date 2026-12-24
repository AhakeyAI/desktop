import AhaKeyConfigShared
import Foundation

enum StudioLaunchAgentMigration {
    static let legacyLabel = StudioPreferencesMigration.legacyID + ".agent"
    private static let completedKey = "ahakey.migration.launchAgent.v1"

    /// Retire only the previous Studio service. A registered KeepAlive job can
    /// outlive its plist, so check launchd once even if the file is missing.
    static func run(in directory: URL, label: String, defaults: UserDefaults, domain: String,
                    replacement: () throws -> Data,
                    launchctl: ([String]) throws -> String = checkedLaunchctl) throws {
        let old = directory.appendingPathComponent(legacyLabel + ".plist")
        let current = directory.appendingPathComponent(label + ".plist")
        let files = FileManager.default
        let hasOldFile = files.fileExists(atPath: old.path)
        guard hasOldFile || !defaults.bool(forKey: completedKey) else { return }

        if hasOldFile {
            let data = try Data(contentsOf: old)
            guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist["Label"] as? String == legacyLabel,
                  let program = (plist["ProgramArguments"] as? [String])?.first,
                  URL(fileURLWithPath: program).lastPathComponent == "ahakeyconfig-agent" else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }

        let jobs = try launchctl(["list"])
        let registered = jobs.split(whereSeparator: \.isNewline).contains {
            $0.split(whereSeparator: \.isWhitespace).last == legacyLabel[...]
        }
        // Build the replacement before stopping a working service. Never adopt
        // the executable path or arguments supplied by the old plist.
        let needsReplacement = hasOldFile && !files.fileExists(atPath: current.path)
        let data = needsReplacement ? try replacement() : nil
        if needsReplacement {
            let overrides = try launchctl(["print-disabled", domain])
            if LaunchAgentConfiguration.systemDisabledOverride(in: overrides, commandSucceeded: true,
                                                               label: legacyLabel) == true,
               LaunchAgentConfiguration.systemDisabledOverride(in: overrides, commandSucceeded: true,
                                                               label: label) == nil {
                _ = try launchctl(["disable", domain + "/" + label])
            }
        }
        if registered {
            _ = try launchctl(["bootout", domain + "/" + legacyLabel])
        }
        // Leave the old plist and marker intact on error so the next attempt
        // can finish the upgrade. Normal BLE ownership decides when to load.
        if let data { try data.write(to: current, options: .atomic) }
        if hasOldFile { try files.removeItem(at: old) }
        defaults.set(true, forKey: completedKey)
    }

    private static func checkedLaunchctl(_ arguments: [String]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        // Drain before waiting. The service list can be larger than the pipe.
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "launchctl", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: output])
        }
        return output
    }
}
