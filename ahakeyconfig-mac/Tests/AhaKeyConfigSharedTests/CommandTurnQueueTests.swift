import XCTest
@testable import AhaKeyConfigShared

final class CommandTurnQueueTests: XCTestCase {
    @MainActor
    private func waitForQueue(_ queue: CommandTurnQueue, count: Int) async {
        for _ in 0..<1000 {
            if queue.waitingCount == count { return }
            await Task.yield()
        }
        XCTFail("queue did not reach expected count \(count)")
    }
    @MainActor
    func testInvalidationDrainsQueuedRequestsAndRequiresReset() async throws {
        let queue = CommandTurnQueue()
        let first = try await queue.acquire()
        let waiting = Task { try await queue.acquire() }
        await waitForQueue(queue, count: 1)
        queue.invalidate()
        XCTAssertFalse(queue.isCurrent(first))
        do { _ = try await waiting.value; XCTFail("invalidated waiter resumed successfully") }
        catch { XCTAssertEqual(error as? CommandTurnQueue.Failure, .invalidated) }
        queue.release(first)
        do { _ = try await queue.acquire(); XCTFail("late ACK/release reopened the channel") }
        catch { XCTAssertEqual(error as? CommandTurnQueue.Failure, .invalidated) }
        queue.reset(generation: 4)
        let fresh = try await queue.acquire()
        XCTAssertEqual(fresh.generation, 4)
        queue.release(fresh)
    }
    @MainActor
    func testCancellationRacingWithHandoffReturnsUnconsumedTurn() async throws {
        let queue = CommandTurnQueue()
        let first = try await queue.acquire()
        let waiting = Task { try await queue.acquire() }
        await waitForQueue(queue, count: 1)
        // Both calls happen before the newly resumed task can run on MainActor.
        queue.release(first)
        waiting.cancel()
        do { _ = try await waiting.value; XCTFail("cancelled handoff returned a ticket") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertFalse(queue.isOccupied)
        let next = try await queue.acquire()
        queue.release(next)
    }
}
