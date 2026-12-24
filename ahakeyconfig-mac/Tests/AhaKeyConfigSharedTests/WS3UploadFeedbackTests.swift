import XCTest
@testable import AhaKeyConfigShared

final class WS3UploadFeedbackTests: XCTestCase {
    func testOldAttemptCannotChangeNewAttemptOrItsConfirmedResult() {
        var feedback = WS3UploadFeedback()
        let old = feedback.begin(entry: 18, generation: 7)
        feedback.connectionChanged(to: 8)
        let new = feedback.begin(entry: 17, generation: 8)
        XCTAssertFalse(feedback.confirm(old, currentGeneration: 8))
        XCTAssertFalse(feedback.fail(old, currentGeneration: 8))
        XCTAssertEqual(feedback.phase, .sending)
        XCTAssertEqual(feedback.entryID, 17)
        XCTAssertTrue(feedback.confirm(new, currentGeneration: 8))
        XCTAssertFalse(feedback.fail(old, currentGeneration: 8))
        XCTAssertEqual(feedback.phase, .confirmed)
    }
}
