import AhaKeyConfigShared
import Combine
import CoreBluetooth
import XCTest
@testable import AhaKeyConfig

final class BLEStatePublicationTests: XCTestCase {
    @MainActor
    func testMissingMalformedAndExpiredFirmwareCannotLeaveAnOldVersionVisible() throws {
        let fixture = try makeManager()
        defer { fixture.manager.stopIDEStateMonitoring(); try? FileManager.default.removeItem(at: fixture.directory) }
        let directory = fixture.directory.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("current-ide-state.json")
        fixture.manager.agentBLEConnectedProvider = { true }
        func load(_ value: [String: Any]) throws {
            try JSONSerialization.data(withJSONObject: value).write(to: file, options: .atomic)
            fixture.manager.startIDEStateMonitoring()
        }
        for invalid: [String: Any] in [[:], ["firmwareMain": 1], ["firmwareMain": -1, "firmwareSub": 0],
            ["firmwareMain": 1, "firmwareSub": 256], ["firmwareMain": true, "firmwareSub": 0],
            ["firmwareMain": 1.5, "firmwareSub": 0]] {
            try load(["firmwareMain": 1, "firmwareSub": 9])
            XCTAssertEqual(fixture.manager.firmwareVersionForDisplay, "v1.9")
            try load(invalid)
            XCTAssertNil(fixture.manager.firmwareVersionForDisplay)
        }
        try load(["firmwareMain": 2, "firmwareSub": 0])
        fixture.manager.agentBLEConnectedProvider = { false }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -200)], ofItemAtPath: file.path)
        fixture.manager.startIDEStateMonitoring()
        XCTAssertNil(fixture.manager.agentFirmwareVersion)
        XCTAssertNil(fixture.manager.firmwareVersionForDisplay)
    }

    func testIdenticalProductionStatusFramesDoNotPublishOrGrowLogs() async throws {
        try await MainActor.run {
            let fixture = try makeManager()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let manager = fixture.manager
            let frame = statusFrame(mode: 1, lever: 1)
            manager.parseProtocolResponse(frame)
            let logCount = manager.logStore.entries.count
            var publications = 0
            let subscription = manager.objectWillChange.sink { publications += 1 }
            for _ in 0..<100 { manager.parseProtocolResponse(frame) }
            XCTAssertEqual(publications, 0)
            XCTAssertEqual(manager.logStore.entries.count, logCount)
            XCTAssertEqual(manager.batteryLevel, 80)
            XCTAssertEqual(manager.workMode, 1)
            XCTAssertEqual(manager.switchState, 1)
            XCTAssertEqual(manager.supportsConfigurableLighting, true)

            manager.parseProtocolResponse(statusFrame(mode: 2, lever: 0))
            XCTAssertEqual(publications, 1)
            XCTAssertEqual(manager.workMode, 2)
            XCTAssertEqual(manager.switchState, 0)
            withExtendedLifetime(subscription) {}
        }
    }

    func testCommandCharacteristicDeliversStatusReadback() async throws {
        try await MainActor.run {
            let fixture = try makeManager()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            let frame = statusFrame(mode: 2, lever: 0)
            fixture.manager.handleNotification(from: CBUUID(string: "7343"), data: Data(frame.prefix(5)))
            XCTAssertNotEqual(fixture.manager.workMode, 2)
            fixture.manager.handleNotification(from: CBUUID(string: "7343"), data: Data(frame.dropFirst(5)))
            XCTAssertEqual(fixture.manager.batteryLevel, 80)
            XCTAssertEqual(fixture.manager.workMode, 2)
            XCTAssertEqual(fixture.manager.switchState, 0)
            XCTAssertTrue(fixture.manager.hasFreshCoreStatus)
        }
    }

    private func statusFrame(mode: UInt8, lever: UInt8) -> Data {
        Data([0xAA, 0xBB, 0x00, 80, 0, 1, 2, mode, 1, lever, 35, 0xCC, 0xDD])
    }

    func testAgentHandoffRejectsConnectionCallbacksAfterAnotherOwnerAcquiresLock() async throws {
        try await MainActor.run {
            let fixture = try makeManager()
            defer { try? FileManager.default.removeItem(at: fixture.directory) }
            XCTAssertFalse(fixture.manager.acceptsConnectionCallbacks)
            XCTAssertTrue(fixture.lock.acquire())
            XCTAssertTrue(fixture.manager.acceptsConnectionCallbacks)
            fixture.manager.setSuppressedForAgentOwningKeyboard(true)
            XCTAssertFalse(fixture.manager.acceptsConnectionCallbacks)
            let nextOwner = BLEConnectionLock(lockURL: fixture.directory.appendingPathComponent("owner.lock"))
            XCTAssertTrue(nextOwner.acquire())
            // A queued discovery cannot attach merely because the GUI's flag changes back.
            fixture.manager.setSuppressedForAgentOwningKeyboard(false)
            XCTAssertFalse(fixture.manager.acceptsConnectionCallbacks)
            nextOwner.release()
        }
    }

    func testAgentBatteryStateUpdatesStudioWithoutDirectBLEConnection() async throws {
        let fixture = try await MainActor.run { try makeManager() }
        let stateFile = fixture.directory.appendingPathComponent("state/current-ide-state.json")
        let received = expectation(description: "Agent battery reaches Studio")
        received.assertForOverFulfill = false
        let subscription = await MainActor.run {
            fixture.manager.agentBLEConnectedProvider = { true }
            fixture.manager.startIDEStateMonitoring()
            XCTAssertNil(fixture.manager.batteryLevelForDisplay)
            return fixture.manager.$agentBatteryLevel.sink { value in
                if value == 61 { received.fulfill() }
            }
        }
        try Data("{\"battery\":61,\"switchState\":0,\"lightMode\":1,\"workMode\":0}".utf8)
            .write(to: stateFile, options: .atomic)
        await fulfillment(of: [received], timeout: 2)
        await MainActor.run {
            XCTAssertEqual(fixture.manager.batteryLevelForDisplay, 61)
            XCTAssertEqual(fixture.manager.switchStateForDisplay, 0)
            XCTAssertEqual(fixture.manager.workModeForDisplay, 0)
            fixture.manager.agentBLEConnectedProvider = { false }
            // A fresh reference cache must not masquerade as a live device.
            XCTAssertEqual(fixture.manager.agentBatteryLevel, 61)
            XCTAssertNil(fixture.manager.batteryLevelForDisplay)
            XCTAssertNil(fixture.manager.switchStateForDisplay)
            XCTAssertNil(fixture.manager.workModeForDisplay)
            fixture.manager.stopIDEStateMonitoring()
            subscription.cancel()
        }
        try FileManager.default.removeItem(at: fixture.directory)
    }

    func testAgentPublishesNewDeviceIdentityEvenWhenModeIsUnchanged() async throws {
        try await MainActor.run {
            let fixture = try makeManager()
            defer { fixture.manager.stopIDEStateMonitoring(); try? FileManager.default.removeItem(at: fixture.directory) }
            let manager = fixture.manager
            manager.agentBLEConnectedProvider = { true }
            let directory = fixture.directory.appendingPathComponent("state")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("current-ide-state.json")
            let first = UUID().uuidString, second = UUID().uuidString
            var identities: [String] = []
            let subscription = NotificationCenter.default.publisher(for: .ahaKeyKeyboardWorkModeChanged, object: manager)
                .sink { note in
                    if let id = note.userInfo?["deviceID"] as? String { identities.append(id) }
                }
            for id in [first, first, second] {
                let data = try JSONSerialization.data(withJSONObject: ["workMode": 2, "deviceUUID": id, "deviceName": "AhaKey Test"])
                try data.write(to: file, options: .atomic)
                manager.startIDEStateMonitoring()
            }
            XCTAssertEqual(identities, [first, second])
            withExtendedLifetime(subscription) {}
        }
    }

    @MainActor
    private func makeManager() throws -> (manager: AhaKeyBLEManager, directory: URL, lock: BLEConnectionLock) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let logs = BLELogStore(
            verboseLogFileURL: directory.appendingPathComponent("verbose.log"),
            persistentLogFileURL: directory.appendingPathComponent("persistent.log")
        )
        let lock = BLEConnectionLock(lockURL: directory.appendingPathComponent("owner.lock"))
        let manager = AhaKeyBLEManager(
            startServices: false, logStore: logs,
            connectionLock: lock, ideStateDirectoryURL: directory.appendingPathComponent("state")
        )
        return (manager, directory, lock)
    }
}
