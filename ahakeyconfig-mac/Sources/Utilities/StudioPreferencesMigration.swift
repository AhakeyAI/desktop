import Foundation

enum StudioPreferencesMigration {
    static let legacyID = "lab.jawa.ahakeyconfig"
    static let currentID = "labs.aha.ahakeyconfig"
    private static let completedKey = "ahakey.migration.studioPreferences.v1"

    // Run before SwiftUI creates @AppStorage, the BLE manager or the language initializer.
    static func run(defaults: UserDefaults = .standard, bundleID: String? = Bundle.main.bundleIdentifier) {
        guard let bundleID, [currentID, currentID + ".debug"].contains(bundleID),
              !defaults.bool(forKey: completedKey) else { return }
        let source = legacyID + bundleID.dropFirst(currentID.count)
        let legacy = defaults.persistentDomain(forName: source) ?? [:]
        importMissing(legacy, into: defaults)
    }

    static func importMissing(_ legacy: [String: Any], into defaults: UserDefaults) {
        guard !defaults.bool(forKey: completedKey) else { return }
        // Copy user settings only. Credentials, permission probes and process state
        // belong to the installation that created them.
        for (key, value) in legacy {
            let destination: String
            switch key {
            case legacyID + ".bluetoothConnectionOwner", legacyID + ".followTerminalForeground":
                destination = currentID + key.dropFirst(legacyID.count)
            case "AhaKeySelectedLanguage", "vibeBar.enabled", "deviceInfo.selectedHookClients",
                 "keyMappingConfig", "codexDesktopLeverChoiceV1":
                destination = key
            default:
                guard key.hasPrefix("ahakey.studio.") || key.hasPrefix("ahakey.mode.") ||
                      key.hasPrefix("nativeSpeech.") else { continue }
                destination = key
            }
            if defaults.object(forKey: destination) == nil {
                defaults.set(value, forKey: destination)
            }
        }
        // 0.2.3 drafts predate per-keyboard storage. Never assign them to a UUID
        // based on whichever keyboard happens to be connected during the upgrade.
        for key in ["ahakey.studio.draft.v1", "ahakey.studio.synced.v1", "ahakey.mode.customNames.v1"] {
            let unassigned = StudioDeviceScope(nil).key(key)
            if legacy[key] != nil, defaults.object(forKey: unassigned) == nil,
               let value = defaults.object(forKey: key) {
                defaults.set(value, forKey: unassigned)
            }
        }
        defaults.set(true, forKey: completedKey)
    }
}
