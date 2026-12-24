import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class OrdinaryKeyReadbackTests: XCTestCase {
    func testWrongKeyAndTruncatedPayloadNeverBecomeAppliedState() {
        let frame = Data([0xAA, 0xBB, 0x87, 0x00, 0, 1, 0x73, 2, 0x3E, 0x00, 0, 0xCC, 0xDD])
        XCTAssertEqual(OrdinaryKeyReadbackResult.parse(frame, requestedMode: 0, requestedKeyIndex: 0), .malformed)
        XCTAssertEqual(OrdinaryKeyReadbackResult.parse(Data(frame.dropFirst()), requestedMode: 0, requestedKeyIndex: 1), .malformed)
    }
}
