import CoreBluetooth
import XCTest
@testable import AhaKeyConfig

final class BluetoothSetupStateTests: XCTestCase {
    func testPermissionAndPowerAreReportedIndependently() {
        XCTAssertEqual(BluetoothSetupState(permissionGranted: false, powerState: .poweredOn), .permissionNeeded)
        XCTAssertEqual(BluetoothSetupState(permissionGranted: true, powerState: .poweredOff), .powerOff)
        XCTAssertEqual(BluetoothSetupState(permissionGranted: true, powerState: .poweredOn), .ready)
        XCTAssertEqual(BluetoothSetupState(permissionGranted: true, powerState: .unknown), .checking)
        XCTAssertEqual(BluetoothSetupState(permissionGranted: true, powerState: .resetting), .checking)
        XCTAssertEqual(BluetoothSetupState(permissionGranted: false, powerState: .unknown,
            authorizationChangedExternally: true), .restartRequired)
    }

    func testOnlyActionableStatesExposeNavigation() {
        XCTAssertEqual(BluetoothSetupState.powerOff.actionTitle, "打开蓝牙")
        XCTAssertEqual(BluetoothSetupState.permissionNeeded.actionTitle, "去设置")
        XCTAssertEqual(BluetoothSetupState.restartRequired.actionTitle, "重启生效")
        XCTAssertNil(BluetoothSetupState.checking.actionTitle)
        XCTAssertNil(BluetoothSetupState.ready.actionTitle)
    }
}

final class AgentBluetoothLaunchPolicyTests: XCTestCase {
    func testAgentDoesNotPromptAutomaticallyWithoutItsOwnAuthorization() {
        XCTAssertFalse(AgentBluetoothLaunchPolicy.shouldStartAutomatically(
            owner: .agentDaemon, applicationGranted: true, agentAuthorization: .notDetermined))
        XCTAssertFalse(AgentBluetoothLaunchPolicy.shouldStartAutomatically(
            owner: .agentDaemon, applicationGranted: true, agentAuthorization: .denied))
        XCTAssertFalse(AgentBluetoothLaunchPolicy.shouldStartAutomatically(
            owner: .agentDaemon, applicationGranted: false, agentAuthorization: .allowedAlways))
    }

    func testAgentStartsAutomaticallyOnlyWhenBothSidesAreReady() {
        XCTAssertTrue(AgentBluetoothLaunchPolicy.shouldStartAutomatically(
            owner: .agentDaemon, applicationGranted: true, agentAuthorization: .allowedAlways))
        XCTAssertTrue(AgentBluetoothLaunchPolicy.shouldStartAutomatically(
            owner: .ahaKeyStudio, applicationGranted: true, agentAuthorization: .notDetermined))
    }
}
