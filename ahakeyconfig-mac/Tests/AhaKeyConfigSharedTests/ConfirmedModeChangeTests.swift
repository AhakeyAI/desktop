import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedModeChangeTests: XCTestCase {
    @MainActor
    func testRequiresAckAndFreshMatchingReadback() async throws {
        var events: [String] = [], reads: [UInt8] = [0, 2]
        let actual = try await ConfirmedModeChange.run(target: 2, checkSession: {}, readMode: {
            events.append("read"); return reads.removeFirst()
        }, writeMode: { target in events.append("ack \(target)") })
        XCTAssertEqual(actual, 2)
        XCTAssertEqual(events, ["read", "ack 2", "read"])
    }

    @MainActor
    func testHandoffAfterAckCannotConfirmThroughNewConnection() async {
        var valid = true, reads = 0
        do {
            _ = try await ConfirmedModeChange.run(target: 1, checkSession: { if !valid { throw CancellationError() } }, readMode: { reads += 1; return 0 }, writeMode: { _ in valid = false })
            XCTFail("ACK from old connection must not establish success")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(reads, 1)
    }
}
