import XCTest
@testable import AhaKeyConfigShared

final class LatestHookActivityTests: XCTestCase {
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
}
