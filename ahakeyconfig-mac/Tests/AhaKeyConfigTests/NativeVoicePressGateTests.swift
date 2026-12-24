import XCTest
@testable import AhaKeyConfig

final class NativeVoicePressGateTests: XCTestCase {
    func testCancelInvalidatesQueuedThresholdAfterTwoDowns() throws {
        var gate = NativeVoicePressGate()
        let pending = try XCTUnwrap(gate.begin(code: 79))
        XCTAssertNil(gate.begin(code: 80))
        gate.cancel()
        // This is the same validity check used before a queued threshold starts audio.
        XCTAssertFalse(gate.isCurrent(pending))
        XCTAssertFalse(gate.end(code: 79))
        XCTAssertFalse(gate.end(code: 80))
    }
}
