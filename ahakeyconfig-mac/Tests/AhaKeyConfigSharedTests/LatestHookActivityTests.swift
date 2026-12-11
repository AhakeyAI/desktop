import XCTest
@testable import AhaKeyConfigShared

final class LatestHookActivityTests: XCTestCase {
    func testLatestActivityKeepsOnlyNewestClientAndHost() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let request: [String: Any] = [
            "cmd": "state",
            "value": 2,
            "task": ["client": "kimi", "session": "session-1", "event": "KimiPostToolUse"],
        ]
        XCTAssertTrue(LatestHookActivity.record(request: request, directory: directory,
            host: .codexDesktop, timestamp: 100))
        XCTAssertEqual(LatestHookActivity.load(directory: directory),
            LatestHookActivity(client: .kimi, host: .codexDesktop, timestamp: 100, stateValue: 2))

        XCTAssertTrue(LatestHookActivity.record(request: request, directory: directory,
            host: .orca, timestamp: 90))
        XCTAssertEqual(LatestHookActivity.load(directory: directory)?.host, .codexDesktop)

        XCTAssertTrue(LatestHookActivity.record(request: request, directory: directory,
            host: .terminal, timestamp: 120))
        XCTAssertEqual(LatestHookActivity.load(directory: directory),
            LatestHookActivity(client: .kimi, host: .terminal, timestamp: 120, stateValue: 2))
    }

    func testCodexSpecializedRouteProducesCodexActivity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = Data(#"{"session_id":"codex-session","hook_event_name":"PostToolUse"}"#.utf8)
        let request = WS3TaskMetadata.enrich(["cmd": "state", "value": 2], client: .codex,
            event: "CodexPostToolUse", stdin: input)
        XCTAssertNotNil(request["task"])
        XCTAssertTrue(LatestHookActivity.record(request: request, directory: directory,
            host: .unidentified, timestamp: 100))
        XCTAssertEqual(LatestHookActivity.load(directory: directory)?.client, .codex)
        XCTAssertEqual(LatestHookActivity.load(directory: directory)?.presentationClient, .codex)
    }

    func testRequestWithoutValidTaskCannotCreateActivity() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertFalse(LatestHookActivity.record(request: ["cmd": "state", "value": 2],
            directory: directory, host: .terminal, timestamp: 100))
        XCTAssertNil(LatestHookActivity.load(directory: directory))
    }

    func testCursorClaudeCompatibilityPayloadNormalizesToCursor() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = Data(#"{"session_id":"f72a07c5","conversation_id":"f72a07c5","cursor_version":"headless","hook_event_name":"preToolUse"}"#.utf8)
        let request = WS3TaskMetadata.enrich(["cmd": "permission", "value": 3], client: .claude,
            event: "PreToolUse", stdin: input)
        XCTAssertTrue(LatestHookActivity.record(request: request, directory: directory,
            host: .unidentified, timestamp: 200))
        XCTAssertEqual(LatestHookActivity.load(directory: directory)?.client, .cursor)
        XCTAssertEqual(LatestHookActivity.load(directory: directory)?.presentationClient, .cursor)
    }

    func testRealClaudePayloadRemainsClaude() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = Data(#"{"session_id":"claude-session-1","hook_event_name":"PreToolUse"}"#.utf8)
        let request = WS3TaskMetadata.enrich(["cmd": "permission", "value": 3], client: .claude,
            event: "PreToolUse", stdin: input)
        XCTAssertTrue(LatestHookActivity.record(request: request, directory: directory,
            host: .terminal, timestamp: 200))
        XCTAssertEqual(LatestHookActivity.load(directory: directory)?.client, .claude)
    }

    func testCompletionHookReplacesActiveState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let running: [String: Any] = [
            "cmd": "state", "value": 7,
            "task": ["client": "codex", "session": "session-1", "event": "CodexUserPromptSubmit"],
        ]
        let completed: [String: Any] = [
            "cmd": "state", "value": 5,
            "task": ["client": "codex", "session": "session-1", "event": "CodexStop"],
        ]
        XCTAssertTrue(LatestHookActivity.record(request: running, directory: directory,
            host: .terminal, timestamp: 100))
        XCTAssertTrue(try XCTUnwrap(LatestHookActivity.load(directory: directory)).isTaskActive)
        XCTAssertTrue(LatestHookActivity.record(request: completed, directory: directory,
            host: .terminal, timestamp: 101))
        let activity = try XCTUnwrap(LatestHookActivity.load(directory: directory))
        XCTAssertEqual(activity.stateValue, 5)
        XCTAssertFalse(activity.isTaskActive)
        XCTAssertTrue(activity.isTaskCompleted)
    }
}
