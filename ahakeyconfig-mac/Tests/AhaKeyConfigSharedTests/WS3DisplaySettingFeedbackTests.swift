import XCTest
@testable import AhaKeyConfigShared

final class WS3DisplaySettingFeedbackTests: XCTestCase {
    func testLateOldSuccessCannotClearInterruptedSaveOrFinishNewAttempt() {
        var feedback = WS3DisplaySettingFeedback()
        let old = feedback.begin(generation: 1, save: .brightness(50))
        XCTAssertTrue(feedback.start(old, currentGeneration: 1))
        let fresh = feedback.begin(generation: 2, save: .singleLight(mode: 3, state: 0, effect: 0))
        XCTAssertEqual(feedback.unconfirmed[.brightness], .brightness(50))
        XCTAssertTrue(feedback.start(fresh, currentGeneration: 2))
        XCTAssertFalse(feedback.succeed(old, currentGeneration: 2))
        XCTAssertFalse(feedback.fail(old, currentGeneration: 2, mayHaveApplied: true))
        // A delayed view onChange must not cancel the fresh task.
        XCTAssertFalse(feedback.connectionChanged(to: 2))
        XCTAssertTrue(feedback.succeed(fresh, currentGeneration: 2))
        XCTAssertEqual(feedback.unconfirmed[.brightness], .brightness(50))
    }
}
