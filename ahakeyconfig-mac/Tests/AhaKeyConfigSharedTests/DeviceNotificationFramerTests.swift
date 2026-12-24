import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class DeviceNotificationFramerTests: XCTestCase {
    func testExpiredFragmentDoesNotConsumeNextNotification() {
        var framer = DeviceNotificationFramer()
        XCTAssertTrue(framer.append(Data([0xAA, 0xBB, 0x00]), at: 10).isEmpty)
        let legacy = Data([0xAA, 0xBB, 0x81, 0, 0xCC, 0xDD])
        XCTAssertEqual(framer.append(legacy, at: 13), [legacy])
    }
}
