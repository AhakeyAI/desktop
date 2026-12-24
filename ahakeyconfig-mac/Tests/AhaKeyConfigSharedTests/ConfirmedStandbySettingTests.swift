import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedStandbySettingTests: XCTestCase {
    @MainActor
    func testReadWriteAckReadSequenceAndNoOp() async throws {
        var values: [UInt16] = [60, 30], events: [String] = []
        let actual = try await ConfirmedStandbySetting.run(target: 30, checkSession: {}, read: {
            events.append("read"); return values.removeFirst()
        }, write: { value in events.append("95 \(value)") })
        XCTAssertEqual(actual, 30)
        XCTAssertEqual(events, ["read", "95 30", "read"])
        events.removeAll()
        _ = try await ConfirmedStandbySetting.run(target: 30, checkSession: {}, read: { 30 }, write: { _ in events.append("unexpected write") })
        XCTAssertTrue(events.isEmpty)
    }
}
