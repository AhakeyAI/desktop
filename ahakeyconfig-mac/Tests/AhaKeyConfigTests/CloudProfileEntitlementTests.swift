import Foundation
import XCTest
@testable import AhaKeyConfig

final class CloudProfileEntitlementTests: XCTestCase {
    func testMissingServerEntitlementExpiryStaysEmpty() {
        let profile = CloudAccountManager.normalizedProfile([
            "tokenValidUntil": NSNull(),
            "limitDaily": 0,
        ])

        XCTAssertTrue(profile["token_valid_until"] is NSNull)
        XCTAssertFalse(AhaTypeTokenExpiry.isValid(profile["token_valid_until"]))
    }
}
