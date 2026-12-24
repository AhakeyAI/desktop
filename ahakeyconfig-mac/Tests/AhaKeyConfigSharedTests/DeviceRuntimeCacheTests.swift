import XCTest
@testable import AhaKeyConfigShared

final class DeviceRuntimeCacheTests: XCTestCase {
    private let device = UUID()
    private let firstSession = UUID()

    private func snapshot(at timestamp: TimeInterval, battery: Int = 40) -> ConfirmedDeviceSnapshot {
        ConfirmedDeviceSnapshot(sessionID: firstSession, deviceUUID: device, deviceName: "AhaKey",
            battery: battery, switchState: 0, workMode: 2, lightMode: 1, confirmedAt: timestamp)
    }

    func testFreshnessRequiresARecentNonFutureStatus() {
        let snapshot = snapshot(at: 100)
        XCTAssertTrue(snapshot.isFresh(at: 101))
        XCTAssertFalse(snapshot.isFresh(at: 99))
        XCTAssertFalse(snapshot.isFresh(at: 105))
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

    func testYieldOnlyMatchesCurrentUnreadyConnectionAndRespectsCooldown() {
        XCTAssertTrue(ConnectionYieldPolicy.shouldYield(sessionID: firstSession,
            currentSessionID: firstSession, hasValidStatus: false))
        XCTAssertFalse(ConnectionYieldPolicy.shouldYield(sessionID: UUID(),
            currentSessionID: firstSession, hasValidStatus: false))
        XCTAssertFalse(ConnectionYieldPolicy.shouldYield(sessionID: firstSession,
            currentSessionID: firstSession, hasValidStatus: false, editingInProgress: true))
        XCTAssertFalse(ConnectionYieldPolicy.shouldYield(sessionID: firstSession,
            currentSessionID: firstSession, hasValidStatus: true))
        XCTAssertFalse(ConnectionYieldPolicy.shouldAttempt(now: 110, yieldUntil: 120))
        XCTAssertTrue(ConnectionYieldPolicy.shouldAttempt(now: 120, yieldUntil: 120))
    }
}
