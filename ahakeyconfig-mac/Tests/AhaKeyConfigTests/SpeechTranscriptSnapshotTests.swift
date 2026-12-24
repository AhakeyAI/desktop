import XCTest
@testable import AhaKeyConfig

final class SpeechTranscriptSnapshotTests: XCTestCase {
    func testEmptyInterimRetainsLastUsableSnapshot() {
        XCTAssertEqual(SpeechTranscriptSnapshot.applying("  ", to: "已有内容"), "已有内容")
    }
}
