import XCTest
@testable import AhaKeyConfigShared

final class DeviceRuntimeCacheTests: XCTestCase {
    private let device = UUID()
    private let firstSession = UUID()

    private func snapshot(at timestamp: TimeInterval, battery: Int = 40) -> ConfirmedDeviceSnapshot {
        ConfirmedDeviceSnapshot(sessionID: firstSession, deviceUUID: device, deviceName: "AhaKey",
            battery: battery, switchState: 0, workMode: 2, lightMode: 1, confirmedAt: timestamp)
    }

    func testStorePersistsLastConfirmedAndRejectsOlderLateWrites() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("last-confirmed-device.json")
        XCTAssertTrue(LastConfirmedDeviceStore.record(snapshot(at: 100, battery: 45), url: url))
        XCTAssertEqual(LastConfirmedDeviceStore.load(url: url)?.battery, 45)
        XCTAssertFalse(LastConfirmedDeviceStore.record(snapshot(at: 101, battery: 45), url: url))
        XCTAssertEqual(LastConfirmedDeviceStore.load(url: url)?.confirmedAt, 100)
        XCTAssertFalse(LastConfirmedDeviceStore.record(snapshot(at: 99, battery: 90), url: url))
        XCTAssertEqual(LastConfirmedDeviceStore.load(url: url)?.battery, 45)
    }
}
