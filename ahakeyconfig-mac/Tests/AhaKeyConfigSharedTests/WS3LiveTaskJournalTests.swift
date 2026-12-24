import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class WS3LiveTaskJournalTests: XCTestCase {
    private func directory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    private func request(_ state: Int = 2) -> [String: Any] {
        ["cmd": "state", "value": state, "task": ["client": "codex", "session": "private-session-test", "event": "CodexPostToolUse"]]
    }
    func testNewConnectionCannotReplayOrBeEndedByAnOldLease() throws {
        let dir = directory(), first = try WS3LiveTaskJournal.begin(directory: dir, now: 100)
        XCTAssertTrue(WS3LiveTaskJournal.publish(request: request(), directory: dir, now: 101))
        let second = try WS3LiveTaskJournal.begin(directory: dir, now: 102)
        XCTAssertNil(WS3LiveTaskJournal.read(first, directory: dir))
        WS3LiveTaskJournal.end(first, directory: dir)
        XCTAssertEqual(WS3LiveTaskJournal.read(second, directory: dir)?.events.count, 0)
        XCTAssertTrue(WS3LiveTaskJournal.publish(request: request(), directory: dir, now: 103))
    }
}
