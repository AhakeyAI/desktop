import XCTest
@testable import AhaKeyConfigAgent
@testable import AhaKeyConfigShared

final class KimiManagedPermissionSyncTests: XCTestCase {
    private var directory: URL!
    private var config: URL!
    private var control: URL { directory.appendingPathComponent("control") }
    private let hooks = "\n[[hooks]]\ncommand = \"ahakeyconfig-agent hook KimiPreToolUse\"\n"

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        config = directory.appendingPathComponent("config.toml")
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    private func write(_ text: String) throws { try Data(text.utf8).write(to: config, options: .atomic) }
    @discardableResult
    private func sync(_ state: Int?) -> Bool {
        KimiConfigLeverSync.synchronizeManaged(switchState: state, configURL: config, controlDirectory: control)
    }
    private var mode: String? { KimiPermissionModeSync.configuredMode(configURL: config) }
    func testNewLeverActionUsesLatestUserChoiceAsRestorationBaseline() throws {
        try write("default_permission_mode = \"manual\"" + hooks)
        XCTAssertTrue(sync(0))
        try write("default_permission_mode = \"yolo\"" + hooks)
        XCTAssertTrue(sync(0))
        XCTAssertTrue(sync(1)); XCTAssertEqual(mode, "manual")
        XCTAssertTrue(sync(nil)); XCTAssertEqual(mode, "yolo")
    }
    func testAbsentScalarAndUnrelatedChangesSurviveRestoration() throws {
        try write("telemetry = true\n" + hooks)
        XCTAssertTrue(sync(0)); XCTAssertEqual(mode, "auto")
        let changed = try String(contentsOf: config).replacingOccurrences(of: "telemetry = true", with: "telemetry = false # user edit")
        try write(changed)
        XCTAssertTrue(sync(nil)); XCTAssertNil(mode)
        XCTAssertTrue(try String(contentsOf: config).contains("telemetry = false # user edit"))
    }
    func testPauseRestoresNativeDefaultAndRegisteredCustomHome() throws {
        try write("default_permission_mode = \"yolo\"" + hooks)
        XCTAssertTrue(sync(0))
        let unrelated = directory.appendingPathComponent("missing.toml")
        XCTAssertTrue(ApprovalAutomationControl.revoke(.kimi, directory: control,
            codexURL: unrelated, kimiURL: unrelated, cursorDirectory: directory.appendingPathComponent("cursor")))
        XCTAssertEqual(mode, "yolo")
        XCTAssertFalse(sync(0)); XCTAssertEqual(mode, "yolo")
    }
    func testLegacyMissingScalarIsRemovedOnRestore() throws {
        try write("telemetry = true\n" + hooks)
        XCTAssertEqual(KimiManagedPermissionDefaults.synchronize(switchState: 0, configURL: config,
            controlDirectory: control, layout: .legacyPython), .updated)
        XCTAssertTrue(try String(contentsOf: config).contains("default_yolo = true"))
        XCTAssertEqual(KimiManagedPermissionDefaults.synchronize(switchState: nil, configURL: config,
            controlDirectory: control, layout: .legacyPython), .restored)
        XCTAssertFalse(try String(contentsOf: config).contains("default_yolo"))
    }
}
