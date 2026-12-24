import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class WS3MultitaskLightPreviewTests: XCTestCase {
    func testConnectionChangeStopsCleanupAndInvalidatesInsteadOfWritingNewDevice() async {
        var sends = 0, invalidated = 0
        do {
            try await WS3MultitaskLightPreview.run(activate: { $0() }, send: { _ in
                sends += 1
                throw WS3PresentationError.connectionChanged
            }, sleep: { _ in XCTFail() }, cleanupFailed: { invalidated += 1 })
            XCTFail("must fail")
        } catch { XCTAssertEqual(error as? WS3PresentationError, .connectionChanged) }
        XCTAssertEqual(sends, 2) // first snapshot + one failed cleanup validation; no retry
        XCTAssertEqual(invalidated, 1)
    }
}
