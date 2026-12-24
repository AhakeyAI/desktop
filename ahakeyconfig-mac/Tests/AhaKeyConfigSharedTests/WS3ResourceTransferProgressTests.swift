import XCTest
@testable import AhaKeyConfigShared

final class WS3ResourceTransferProgressTests: XCTestCase {
    func testCompletionAndBounds() {
        let value = WS3ResourceTransferProgress(completedBytes: 110, totalBytes: 100, elapsedSeconds: 5)
        XCTAssertEqual(value.completedBytes, 100); XCTAssertEqual(value.estimatedRemainingSeconds, 0)
        let zero = WS3ResourceTransferProgress(completedBytes: -5, totalBytes: -1, elapsedSeconds: 10)
        XCTAssertEqual(zero.completedBytes, 0); XCTAssertNil(zero.bytesPerSecond); XCTAssertNil(zero.estimatedRemainingSeconds)
    }
}
