import XCTest
@testable import AhaKeyConfigShared

final class FirmwareFlashingPreparationTests: XCTestCase {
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
}
