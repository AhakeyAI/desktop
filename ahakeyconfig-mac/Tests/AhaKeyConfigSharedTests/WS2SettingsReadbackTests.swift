import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class WS2SettingsReadbackTests: XCTestCase {
    func testSideSwitchQueryPreservesBinaryActionsAndPositionOrder() {
        let frame = Data([
            0xAA, 0xBB, 0x97, 0, 1, 2,
            3, 4, 0x73, 2, 0xCC, 0xDD,
            0, 0, 0xCC, 0xDD,
        ])
        XCTAssertEqual(WS2SettingsReadback.sideSwitch(frame), SideSwitchReadback(
            physicalState: 1,
            positions: [
                .init(bindType: 3, action: Data([0x73, 2, 0xCC, 0xDD])),
                .init(bindType: 0, action: Data()),
            ]
        ))
        XCTAssertNil(WS2SettingsReadback.sideSwitch(Data([0xAA, 0xBB, 0x97, 0, 0xCC, 0xDD])))
        XCTAssertNil(WS2SettingsReadback.sideSwitch(Data([
            0xAA, 0xBB, 0x97, 0, 1, 2, 0, 1, 0x73, 0, 0, 0xCC, 0xDD,
        ])))
    }
}
