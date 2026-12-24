import XCTest
@testable import AhaKeyConfigShared

final class BLEConnectionAttemptGuardTests: XCTestCase {
    func testConnectedKeyboardBeatsOfflineCachedUUIDWithoutGuessingBetweenDevices() {
        let hw1 = UUID(), hw2 = UUID(), stale = UUID()
        XCTAssertEqual(BLEConnectionAttemptGuard.preferredConnectedID(among: [hw1], previous: hw2), hw1)
        XCTAssertEqual(BLEConnectionAttemptGuard.preferredConnectedID(among: [hw1, hw2], previous: hw2), hw2)
        XCTAssertNil(BLEConnectionAttemptGuard.preferredConnectedID(among: [hw1, hw2], previous: stale))
        XCTAssertNil(BLEConnectionAttemptGuard.preferredConnectedID(among: [], previous: stale))
    }

    func testNewDeviceTimeoutRequiresCancellationAndUserRetry() throws {
        var guardState = BLEConnectionAttemptGuard()
        let id = UUID()
        let attempt = try XCTUnwrap(guardState.begin(target: id, retryAutomatically: false))
        XCTAssertNil(guardState.begin(target: id, retryAutomatically: false))
        XCTAssertTrue(guardState.timeOut(attempt))
        XCTAssertTrue(guardState.requiresManualRetry)
        XCTAssertFalse(guardState.connected(target: id), "late connect must be cancelled")
        XCTAssertFalse(guardState.resumeByUser(), "wait for native cancellation completion")
        XCTAssertFalse(guardState.ended(target: UUID()))
        XCTAssertTrue(guardState.ended(target: id))
        XCTAssertNil(guardState.begin(target: id, retryAutomatically: false))
        XCTAssertTrue(guardState.resumeByUser())
        let next = try XCTUnwrap(guardState.begin(target: id, retryAutomatically: false))
        XCTAssertFalse(guardState.timeOut(attempt), "old timer cannot cancel a new attempt")
        XCTAssertTrue(guardState.timeOut(next))
    }
    func testPairingPauseSurvivesTransportResetAndRejectsLateCallbacks() throws {
        var guardState = BLEConnectionAttemptGuard()
        let id = UUID()
        _ = try XCTUnwrap(guardState.begin(target: id, retryAutomatically: true))
        guardState.pauseForPairing()
        guardState.reset()
        XCTAssertTrue(guardState.requiresManualRetry)
        XCTAssertFalse(guardState.mayBegin)
        XCTAssertFalse(guardState.connected(target: id))
        XCTAssertTrue(guardState.resumeByUser())
        XCTAssertNotNil(guardState.begin(target: id, retryAutomatically: false))
    }

    func testVerifiedManualConnectionCanResumeAgentAfterTransportReset() throws {
        var guardState = BLEConnectionAttemptGuard()
        let id = UUID()
        _ = try XCTUnwrap(guardState.begin(target: id, retryAutomatically: true))
        guardState.pauseForPairing()
        XCTAssertTrue(guardState.ended(target: id))
        guardState.reset()
        XCTAssertFalse(guardState.mayBegin)
        guardState.resumeAfterVerifiedConnection()
        XCTAssertTrue(guardState.mayBegin)
        XCTAssertNotNil(guardState.begin(target: id, retryAutomatically: true))
    }
}
