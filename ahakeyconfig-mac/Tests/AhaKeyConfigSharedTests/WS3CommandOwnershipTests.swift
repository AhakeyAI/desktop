import XCTest
@testable import AhaKeyConfigShared

final class WS3CommandOwnershipTests: XCTestCase {
    func testOrdinaryQueuedWritesCannotPassDisplayOwnerOrBorrowResourceGrant() {
        let mode = Data([0xAA, 0xBB, 0x92, 3, 0xCC, 0xDD])
        XCTAssertNil(WS3CommandOwnership.negotiatedGrant(for: mode))
        XCTAssertFalse(WS3CommandOwnership.permits(mode, uploading: true, updating: false, grant: .mode))
        XCTAssertFalse(WS3CommandOwnership.permits(mode, uploading: false, updating: true, grant: .mode))
        XCTAssertTrue(WS3CommandOwnership.permits(mode, uploading: false, updating: false, grant: .mode))
        XCTAssertTrue(WS3CommandOwnership.permits(Data([0xAA, 0xBB, 0x88, 0, 0xCC, 0xDD]), uploading: true, updating: false, grant: .none))
    }
}
