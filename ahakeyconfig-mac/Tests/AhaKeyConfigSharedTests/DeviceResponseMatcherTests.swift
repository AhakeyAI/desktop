import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class DeviceResponseMatcherTests: XCTestCase {
    func testReadbackDoesNotAcceptWriteAck() {
        let request = Data([0xAA, 0xBB, 0x95, 0xCC, 0xDD])
        let ack = Data([0xAA, 0xBB, 0x95, 0, 0xCC, 0xDD])
        let readback = Data([0xAA, 0xBB, 0x95, 0, 30, 0, 0xCC, 0xDD])
        XCTAssertFalse(DeviceResponseMatcher.matches(request: request, expectedCommand: 0x95, response: ack))
        XCTAssertTrue(DeviceResponseMatcher.matches(request: request, expectedCommand: 0x95, response: readback))
    }
}
