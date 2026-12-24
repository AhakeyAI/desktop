import XCTest
@testable import AhaKeyConfigShared

final class WS3TaskObservationTests: XCTestCase {
    private func metadata(_ session: String, client: WS3TaskClient = .codex, event: String = "CodexPreToolUse") -> WS3TaskMetadata {
        WS3TaskMetadata(client: client, session: session, event: event)!
    }

    func testLifecycleDoesNotInventTasksForIdleOrEndAndDoesNotGuessForeground() {
        var registry = WS3TaskRegistry()
        registry.observe(metadata("idle"), state: 4, at: 0)
        registry.observe(metadata("gone"), state: 8, at: 0)
        XCTAssertTrue(registry.overview(connected: true, at: 0).tasks.isEmpty)
        registry.observe(metadata("a"), state: 7, at: 1)
        registry.observe(metadata("a"), state: 2, at: 2)
        XCTAssertEqual(registry.snapshot(at: 2).slots[0], WS3TaskSlot(state: .running))
        registry.observe(metadata("a"), state: 5, at: 3)
        XCTAssertEqual(registry.snapshot(at: 3).slots[0]?.state, .done)
        registry.observe(metadata("a"), state: 8, at: 4)
        XCTAssertTrue(registry.overview(connected: true, at: 4).tasks.isEmpty)
        registry.observe(metadata("b", client: .claude, event: "PreCompact"), state: 0, at: 5)
        XCTAssertEqual(registry.snapshot(at: 5).slots[0]?.state, .running)
    }
}
