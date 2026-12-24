import XCTest
@testable import AhaKeyConfig

final class StudioUpgradeTests: XCTestCase {
    private let suite = "StudioUpgradeTests.\(UUID())"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let oldLabel = "lab.jawa.ahakeyconfig.agent"
    private let label = "labs.aha.ahakeyconfig.agent"
    private var old: URL { directory.appendingPathComponent(oldLabel + ".plist") }
    private var current: URL { directory.appendingPathComponent(label + ".plist") }
    private var calls: [[String]] = []

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: directory)
    }

    func testImportsDeviceDraftAndBaselineWithoutOverwritingNewerSettings() throws {
        let a = StudioDeviceScope(UUID().uuidString), b = StudioDeviceScope(UUID().uuidString)
        let draft = try JSONEncoder().encode(AhaKeyStudioDraft.default)
        let newer = Data("current".utf8)
        defaults.set(newer, forKey: b.key("ahakey.studio.draft.v1"))
        defaults.set(false, forKey: "vibeBar.enabled")
        let legacy: [String: Any] = [
            a.key("ahakey.studio.draft.v1"): draft, a.key("ahakey.studio.synced.v1"): draft,
            b.key("ahakey.studio.draft.v1"): draft, "vibeBar.enabled": true, "AhaKeySelectedLanguage": "ko",
            "lab.jawa.ahakeyconfig.bluetoothConnectionOwner": "ahaKeyStudio",
            "lab.jawa.ahakeyconfig.followTerminalForeground": false,
            "lab.jawa.ahakeyconfig.cloud.accessToken": "fixture",
            "lab.jawa.ahakeyconfig.inputMonitoringConfirmed.path": true
        ]
        StudioPreferencesMigration.importMissing(legacy, into: defaults)
        XCTAssertNotNil(AhaKeyStudioStore.load(from: defaults, scope: a))
        XCTAssertNotNil(AhaKeyStudioStore.loadSynced(from: defaults, scope: a))
        XCTAssertNil(AhaKeyStudioStore.loadSynced(from: defaults, scope: b))
        XCTAssertEqual(defaults.data(forKey: b.key("ahakey.studio.draft.v1")), newer)
        XCTAssertFalse(defaults.bool(forKey: "vibeBar.enabled"))
        XCTAssertEqual(defaults.string(forKey: "AhaKeySelectedLanguage"), "ko")
        XCTAssertEqual(defaults.string(forKey: "labs.aha.ahakeyconfig.bluetoothConnectionOwner"), "ahaKeyStudio")
        XCTAssertEqual(defaults.object(forKey: "labs.aha.ahakeyconfig.followTerminalForeground") as? Bool, false)
        XCTAssertNil(defaults.object(forKey: "labs.aha.ahakeyconfig.cloud.accessToken"))
        XCTAssertNil(defaults.object(forKey: "labs.aha.ahakeyconfig.inputMonitoringConfirmed.path"))
        defaults.removeObject(forKey: a.key("ahakey.studio.draft.v1"))
        StudioPreferencesMigration.importMissing(legacy, into: defaults)
        XCTAssertNil(defaults.object(forKey: a.key("ahakey.studio.draft.v1")))
    }

    func testPreDeviceDraftIsAvailableOnlyInUnassignedWorkspace() throws {
        let data = try JSONEncoder().encode(AhaKeyStudioDraft.default)
        StudioPreferencesMigration.importMissing(["ahakey.studio.draft.v1": data], into: defaults)
        XCTAssertNotNil(AhaKeyStudioStore.load(from: defaults, scope: StudioDeviceScope(nil)))
        XCTAssertNil(AhaKeyStudioStore.load(from: defaults, scope: StudioDeviceScope(UUID().uuidString)))
    }

    private func installLegacyFile(label: String? = nil) throws {
        let plist: [String: Any] = ["Label": label ?? oldLabel, "KeepAlive": true,
            "ProgramArguments": ["/old/ahakeyconfig-agent", "--socket", "/tmp/ahakey.sock"]]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: old)
    }

    private func migrate(jobs: String = "", overrides: String = "", failBootout: Bool = false) throws {
        try StudioLaunchAgentMigration.run(in: directory, label: label, defaults: defaults, domain: "gui/501",
            replacement: { Data("current bundle".utf8) }, launchctl: { args in
                self.calls.append(args)
                if args.first == "bootout" && failBootout { throw CocoaError(.fileWriteNoPermission) }
                return args == ["list"] ? jobs : overrides
            })
    }

    func testLegacyKeepAliveIsBootedOutOnceAndDisabledOverrideSurvives() throws {
        try installLegacyFile()
        try migrate(jobs: "-\t0\t\(oldLabel)\n", overrides: "\"\(oldLabel)\" => disabled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(try Data(contentsOf: current), Data("current bundle".utf8))
        try migrate()
        XCTAssertEqual(calls, [["list"], ["print-disabled", "gui/501"], ["disable", "gui/501/" + label],
                               ["bootout", "gui/501/" + oldLabel]])
    }

    func testBothVersionsInstalledPreservesNewPlistAndOnlyRetiresOldJob() throws {
        try installLegacyFile()
        let newer = Data("already upgraded".utf8)
        try newer.write(to: current)
        try migrate(jobs: "11 0 \(label)\n12 0 \(oldLabel)")
        XCTAssertEqual(calls, [["list"], ["bootout", "gui/501/" + oldLabel]])
        XCTAssertEqual(try Data(contentsOf: current), newer)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testBootoutFailureLeavesOldInstallForRetry() throws {
        try installLegacyFile()
        XCTAssertThrowsError(try migrate(jobs: "21 0 \(oldLabel)", failBootout: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
        try migrate(jobs: "21 0 \(oldLabel)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    func testOrphanedJobDoesNotReinstallAgent() throws {
        try migrate(jobs: "42 0 \(oldLabel)")
        XCTAssertEqual(calls, [["list"], ["bootout", "gui/501/" + oldLabel]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
    }

    func testStoppedJobAndSimilarlyNamedServiceAreNotStartedOrStopped() throws {
        try installLegacyFile()
        try migrate(jobs: "11 0 \(oldLabel).hil")
        XCTAssertEqual(calls, [["list"], ["print-disabled", "gui/501"]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
    }

    func testUnrelatedPlistIsNeverRemoved() throws {
        try installLegacyFile(label: "other.service")
        XCTAssertThrowsError(try migrate())
        XCTAssertTrue(calls.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
    }
}
