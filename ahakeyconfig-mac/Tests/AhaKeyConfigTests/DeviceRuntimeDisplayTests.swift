import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class DeviceRuntimeDisplayTests: XCTestCase {
    func testDisconnectedDisplayUsesLastConfirmedValuesWithStaleMarker() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let device = UUID(), session = UUID()
        let snapshot = ConfirmedDeviceSnapshot(sessionID: session, deviceUUID: device,
            deviceName: "AhaKey", battery: 42, switchState: 0, workMode: 2, lightMode: 1,
            confirmedAt: 100)
        XCTAssertTrue(LastConfirmedDeviceStore.record(snapshot,
            url: directory.appendingPathComponent("last-confirmed-device.json")))
        let manager = AhaKeyBLEManager(startServices: false, logStore: BLELogStore(),
            connectionLock: BLEConnectionLock(lockURL: directory.appendingPathComponent("ble.lock")),
            ideStateDirectoryURL: directory)
        XCTAssertEqual(manager.deviceNameForDisplay, "AhaKey")
        XCTAssertEqual(manager.batteryLevelForDisplay, 42)
        XCTAssertEqual(manager.switchStateForDisplay, 0)
        XCTAssertNil(manager.workModeForDisplay)
        XCTAssertEqual(manager.lightModeForDisplay, 1)
        XCTAssertEqual(manager.leverTitleForDisplay, "上次自动")
        XCTAssertTrue(manager.telemetryIsStaleForDisplay)
    }
}
