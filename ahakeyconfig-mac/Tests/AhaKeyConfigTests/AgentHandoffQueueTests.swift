import XCTest
@testable import AhaKeyConfig

final class AgentHandoffQueueTests: XCTestCase {
    @MainActor
    func testSlowUnloadDoesNotBlockUIOrOverlapReplacement() async {
        let queue = AgentHandoffQueue()
        let entered = expectation(description: "unload started")
        let release = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        var revision = 1
        let old = Task { @MainActor in
            await queue.run(isCurrent: { revision == 1 }) {
                XCTAssertFalse(Thread.isMainThread)
                entered.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 3), .success)
                finished.signal()
                return 1
            }
        }
        await fulfillment(of: [entered], timeout: 2)
        revision = 2
        let replacement = Task { @MainActor in
            await queue.run(isCurrent: { revision == 2 }) {
                XCTAssertEqual(finished.wait(timeout: .now()), .success)
                return 2
            }
        }
        await Task.yield()
        release.signal()
        let stale = await old.value
        let current = await replacement.value
        XCTAssertNil(stale)
        XCTAssertEqual(current, 2)
    }

    @MainActor
    func testRevokedStartDoesNotExecute() async {
        let queue = AgentHandoffQueue()
        let result = await queue.run(isCurrent: { false }) {
            XCTFail("A superseded transition must not start launchd")
            return true
        }
        XCTAssertNil(result)
    }

    func testReturningFromEditingDoesNotImmediatelyRetakeBluetoothForAllKeys() {
        var reads = StudioReconnectKeyRead()
        XCTAssertTrue(reads.begin(deviceID: "A", canRead: true))
        reads.finish(movedOwnership: false)
        reads.expectHandoff()
        reads.observeDisconnect(isHandingOff: false)
        reads.observeConnection(deviceID: "A")
        XCTAssertFalse(reads.begin(deviceID: "A", canRead: true))
        reads.observeDisconnect(isHandingOff: false)
        reads.observeConnection(deviceID: "A")
        XCTAssertTrue(reads.begin(deviceID: "A", canRead: true))
        reads.finish(movedOwnership: false)
        reads.expectHandoff()
        XCTAssertTrue(reads.begin(deviceID: "B", canRead: true))
    }
}
