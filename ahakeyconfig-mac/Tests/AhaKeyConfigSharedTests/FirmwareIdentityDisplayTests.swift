import XCTest
@testable import AhaKeyConfigShared

final class FirmwareIdentityDisplayTests: XCTestCase {
    func testOnlyFramedSuccessfulCatalogReplyCanSupplyAnIdentity() {
        let key = FirmwareCapabilityProfile.hw1SaveRepairCatalogKey
        let frame = Data([0xAA, 0xBB, 0x9F, 0]) + Data(key.utf8) + Data([0xCC, 0xDD])
        XCTAssertEqual(FirmwareIdentityDisplay.catalogKey(from: frame), key)
        for invalid in [Data([0xAA, 0xBB, 0x9F, 0, 0xCC, 0xDD]),
                        Data([0xAA, 0xBB, 0x9F, 1]) + Data(key.utf8) + Data([0xCC, 0xDD]),
                        frame.dropLast(), Data([0xAA, 0xBB, 0x00, 0]) + Data(key.utf8) + Data([0xCC, 0xDD])] {
            XCTAssertNil(FirmwareIdentityDisplay.catalogKey(from: Data(invalid)))
        }
    }
}
