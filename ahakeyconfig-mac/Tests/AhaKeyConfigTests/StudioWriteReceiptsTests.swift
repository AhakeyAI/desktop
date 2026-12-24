import XCTest
@testable import AhaKeyConfig

final class StudioWriteReceiptsTests: XCTestCase {
    func testMalformedOrExcessiveIdentifiersAreNotLoaded() {
        XCTAssertTrue(StudioWriteReceipts.decode(Data()).isEmpty)
        XCTAssertTrue(StudioWriteReceipts.decode(Data("[42]".utf8)).isEmpty)
        XCTAssertTrue(StudioWriteReceipts.decode(StudioWriteReceipts.encode([String(repeating: "A", count: 257)])).isEmpty)
    }
}
