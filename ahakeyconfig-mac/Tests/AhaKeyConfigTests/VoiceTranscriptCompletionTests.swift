import XCTest
@testable import AhaKeyConfig

@MainActor
final class VoiceTranscriptCompletionTests: XCTestCase {
    func testAlreadyStaleCompletionDoesNotStartCloudProcessing() async {
        let result = await VoiceTranscriptCompletion.run(text: "original", ticket: UUID(),
            currentTicket: { UUID() }, process: { _ in
                XCTFail("old completion must not start a cloud request")
                return "processed"
            })
        XCTAssertEqual(result, .deferred("original"))
    }
}
