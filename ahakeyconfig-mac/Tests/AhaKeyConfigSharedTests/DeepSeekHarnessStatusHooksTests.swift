import XCTest
@testable import AhaKeyConfigShared

final class DeepSeekHarnessStatusHooksTests: XCTestCase {
    func testOfficialBridgeInstallsAndUninstallsWithoutChangingExistingPatchEntries() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let patch = home.appendingPathComponent(".dsh/profiles/desktop/cordis.patch.yml")
        try FileManager.default.createDirectory(at: patch.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "- id: existing\n  name: existing-plugin\n".write(to: patch, atomically: true, encoding: .utf8)
        let hooks = try DeepSeekHarnessStatusHooks(home: home, entryPath: "/bin/echo")
        try hooks.update(install: true)
        XCTAssertTrue(hooks.isConfigured())
        let installed = try String(contentsOf: patch, encoding: .utf8)
        XCTAssertTrue(installed.contains("existing-plugin"))
        XCTAssertTrue(installed.contains("@deepseek-ai/dsh-hooks-claude-code"))
        try hooks.update(install: false)
        XCTAssertFalse(hooks.isConfigured())
        XCTAssertTrue(try String(contentsOf: patch, encoding: .utf8).contains("existing-plugin"))
        XCTAssertFalse(try String(contentsOf: patch, encoding: .utf8).contains("ahakey-studio-status"))
    }

    func testEveryDeepSeekEventProducesHarnessIdentity() throws {
        let payload = Data(#"{"session_id":"session-1"}"#.utf8)
        let expectations: [(DeepSeekHarnessStatusHooks.Event, Int)] = [
            (.sessionStart, 4), (.preToolUse, 3), (.postToolUse, 7), (.stop, 5),
        ]
        for (event, value) in expectations {
            let request = try XCTUnwrap(event.stateRequest(from: payload))
            XCTAssertEqual(request["value"] as? Int, value)
            let task = try XCTUnwrap(request["task"] as? [String: String])
            XCTAssertEqual(task["client"], "deepSeekHarness")
            XCTAssertEqual(task["session"], "session-1")
            XCTAssertEqual(task["event"], event.hookArgument)
        }
    }
}
