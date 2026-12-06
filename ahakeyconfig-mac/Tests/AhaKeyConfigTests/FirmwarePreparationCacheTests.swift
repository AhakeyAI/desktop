import AhaKeyConfigShared
import XCTest
@testable import AhaKeyConfig

final class FirmwarePreparationCacheTests: XCTestCase {
    @MainActor
    func testDisconnectAndRelaunchKeepHardwareWithoutGrantingLiveIdentity() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "FirmwarePreparationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let manager = makeManager(directory: directory, defaults: defaults)
        let uuid = UUID()
        manager.recordFirmwarePreparationIdentity(uuid: uuid, catalogKey: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        manager.disconnect()
        XCTAssertEqual(manager.firmwarePreparation.hardware, .hw2)
        XCTAssertNil(manager.firmwareCatalogKeyForDisplay)
        XCTAssertNil(manager.firmwareCapabilityProfile)
        let relaunched = makeManager(directory: directory, defaults: defaults)
        XCTAssertEqual(relaunched.firmwarePreparation.hardware, .hw2)
        relaunched.selectFirmwarePreparationDevice(UUID())
        XCTAssertNil(relaunched.firmwarePreparation.hardware)
        XCTAssertNil(makeManager(directory: directory, defaults: defaults).firmwarePreparation.hardware)
    }

    @MainActor
    func testAgentCacheRequiresLiveConnectionAndDeviceUUIDAndSwitchesBeforeNewKeyArrives() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let stateDirectory = directory.appendingPathComponent("state")
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let manager = makeManager(directory: directory)
        defer { manager.stopIDEStateMonitoring(); try? FileManager.default.removeItem(at: directory) }
        let file = stateDirectory.appendingPathComponent("current-ide-state.json")
        let first = UUID(), second = UUID()
        func load(_ uuid: UUID?, key: String?) throws {
            var state: [String: Any] = ["firmwareMain": 1, "firmwareSub": 0]
            state["deviceUUID"] = uuid?.uuidString
            state["firmwareCatalogKey"] = key
            try JSONSerialization.data(withJSONObject: state).write(to: file, options: .atomic)
            manager.startIDEStateMonitoring()
        }
        try load(first, key: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        XCTAssertNil(manager.firmwarePreparation.hardware, "Offline shared state cannot seed hardware history")
        manager.agentBLEConnectedProvider = { true }
        try load(nil, key: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        XCTAssertNil(manager.firmwarePreparation.hardware, "A key without a device UUID is insufficient")
        try load(first, key: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        XCTAssertEqual(manager.firmwarePreparation.hardware, .hw2)
        try load(first, key: nil)
        XCTAssertEqual(manager.firmwarePreparation.hardware, .hw2, "Same-device probe gaps keep hardware history")
        try load(nil, key: nil)
        XCTAssertEqual(manager.firmwarePreparation.hardware, .hw2, "Disconnect notification may precede the Agent heartbeat")
        try load(second, key: nil)
        XCTAssertNil(manager.firmwarePreparation.hardware, "A different device must not inherit HW2 steps")
        try load(second, key: FirmwareCapabilityProfile.hw1SaveRepairCatalogKey)
        XCTAssertEqual(manager.firmwarePreparation.hardware, .hw1)
        manager.agentBLEConnectedProvider = { false }
        try load(nil, key: nil)
        XCTAssertEqual(manager.firmwarePreparation.hardware, .hw1)
    }

    @MainActor
    private func makeManager(directory: URL, defaults: UserDefaults? = nil) -> AhaKeyBLEManager {
        AhaKeyBLEManager(startServices: false,
            logStore: BLELogStore(verboseLogFileURL: directory.appendingPathComponent("verbose.log"),
                                  persistentLogFileURL: directory.appendingPathComponent("persistent.log")),
            connectionLock: BLEConnectionLock(lockURL: directory.appendingPathComponent("owner.lock")),
            ideStateDirectoryURL: directory.appendingPathComponent("state"), firmwarePreparationDefaults: defaults)
    }
}
