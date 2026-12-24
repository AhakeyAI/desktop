import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class RestoreChannelAdmissionTests: XCTestCase {
    func testCancellationDoesNotConsumeOrClearCommandTurn() async throws {
        let turns = CommandTurnQueue()
        let owner = try await turns.acquire()
        defer { turns.release(owner) }
        let task = Task { @MainActor in
            try await RestoreChannelAdmission.waitUntilIdle(isIdle: { !turns.isOccupied }, checkSession: {}, pause: {
                throw CancellationError()
            })
        }
        do { try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(turns.isCurrent(owner))
    }
}
