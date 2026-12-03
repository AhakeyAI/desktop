import XCTest
@testable import AhaKeyConfigShared

final class FirmwareFlashingPreparationTests: XCTestCase {
    func testCatalogReadbackRequiresSameKeyboardAndFirmwareKey() {
        let first = UUID()
        let second = UUID()
        let key = "x1-c582-hw1-p1-1.0.1-r001"
        var preparation = FirmwareFlashingPreparation()
        preparation.record(deviceUUID: first, catalogKey: key)
        XCTAssertTrue(preparation.matchesCatalogReadback(deviceUUID: first, identity: .key(key)))
        XCTAssertFalse(preparation.matchesCatalogReadback(deviceUUID: first, identity: .key("x1-c582-hw1-p1-1.0.1-r002")))
        preparation.record(deviceUUID: second, catalogKey: key)
        XCTAssertFalse(preparation.matchesCatalogReadback(deviceUUID: first, identity: .key(key)))
    }

    func testFactoryLegacyAndUnrecognizedVersionsDefaultToHW1FlashingSteps() {
        var cache = FirmwareFlashingPreparation()
        XCTAssertEqual(cache.hardwareForFlashing, .hw1)
        let uuid = UUID()
        for key in [nil, "legacy-factory", "x1-c582-hw3-p1-1.0.1-r001"] {
            cache.record(deviceUUID: uuid, catalogKey: key)
            XCTAssertEqual(cache.hardwareForFlashing, .hw1)
            XCTAssertEqual(cache.hardwareForFlashing.holdInstruction, "按住语音键。")
            XCTAssertNil(cache.hardware, "The default procedure does not verify an unknown firmware identity")
        }
        cache.record(deviceUUID: uuid, catalogKey: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        XCTAssertEqual(cache.hardwareForFlashing, .hw2)
        cache.selectDevice(UUID())
        XCTAssertEqual(cache.hardwareForFlashing, .hw1, "A different unknown keyboard must not inherit HW2 steps")
    }

    func testDeviceReadbackSelectsOnlyItsOwnInstructions() {
        var cache = FirmwareFlashingPreparation()
        let uuid = UUID()
        XCTAssertNil(cache.hardware)
        cache.record(deviceUUID: uuid, catalogKey: FirmwareCapabilityProfile.hw1SaveRepairCatalogKey)
        XCTAssertEqual(cache.hardware, .hw1)
        XCTAssertEqual(cache.hardware?.holdInstruction, "按住语音键。")
        XCTAssertFalse(cache.hardware!.usbInstruction.contains("电源键"))
        cache.record(deviceUUID: uuid, catalogKey: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        XCTAssertEqual(cache.hardware, .hw2)
        XCTAssertTrue(cache.hardware!.holdInstruction.contains("电源键"))
        cache.record(deviceUUID: uuid, catalogKey: nil)
        XCTAssertNil(cache.hardware)
        XCTAssertEqual(cache.hardwareForFlashing, .hw1)
    }

    func testSameDeviceReconnectAndPersistenceRetainReadbackButNewDeviceClearsIt() throws {
        let uuid = UUID()
        var cache = FirmwareFlashingPreparation()
        cache.record(deviceUUID: uuid, catalogKey: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
        cache = try JSONDecoder().decode(FirmwareFlashingPreparation.self, from: JSONEncoder().encode(cache))
        cache.selectDevice(uuid)
        XCTAssertEqual(cache.hardware, .hw2)
        cache.selectDevice(UUID())
        XCTAssertNil(cache.hardware)
        XCTAssertNil(cache.catalogKey)
    }

    func testMissingMalformedLegacyAndFutureHardwareNeverGuessInstructions() {
        var cache = FirmwareFlashingPreparation()
        let uuid = UUID()
        for key in [nil, "future-device-contract", "x1-c582-hw2-p1-1.0.1-r001\n", "x1-c582-hw3-p1-1.0.1-r001"] {
            cache.record(deviceUUID: uuid, catalogKey: FirmwareCapabilityProfile.hw2FeatureSyncCatalogKey)
            cache.record(deviceUUID: uuid, catalogKey: key)
            XCTAssertNil(cache.hardware)
        }
        cache.selectDevice(nil)
        XCTAssertNil(cache.deviceUUID)
    }
}
