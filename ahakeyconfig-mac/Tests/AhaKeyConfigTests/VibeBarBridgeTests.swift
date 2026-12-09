import XCTest
@testable import AhaKeyConfig

@MainActor
final class VibeBarBridgeTests: XCTestCase {
    func testAgentBatteryWinsWhileCoreHasNoProtocolReadback() {
        XCTAssertEqual(VibeBarBridge.batteryLevel(coreBattery: 0, coreConnected: true,
            coreHasProtocolReadback: false, agentBattery: 29, agentConnected: true), 29)
    }

    func testMissingBatteryIsNotPresentedAsZero() {
        XCTAssertNil(VibeBarBridge.batteryLevel(coreBattery: 0, coreConnected: true,
            coreHasProtocolReadback: false, agentBattery: nil, agentConnected: false))
    }

    func testActualZeroBatteryRemainsValid() {
        XCTAssertEqual(VibeBarBridge.batteryLevel(coreBattery: 0, coreConnected: true,
            coreHasProtocolReadback: true, agentBattery: nil, agentConnected: false), 0)
    }
}
