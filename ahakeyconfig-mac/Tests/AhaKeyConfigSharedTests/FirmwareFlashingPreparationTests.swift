import Foundation
import XCTest
import AhaKeyConfigShared

final class FirmwareFlashingPreparationTests: XCTestCase {
    func testSwitchingKeyboardsClearsOldHardwareInstructions() throws {
        let first = UUID()
        let second = UUID()
        var state = FirmwareFlashingPreparation()
        state.record(deviceUUID: first, catalogKey: "x1-c582-hw1-p1-1.0.1-r001")
        XCTAssertEqual(state.hardware, .hw1)

        let restored = try JSONDecoder().decode(FirmwareFlashingPreparation.self,
                                                from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.hardware, .hw1)
        state.selectDevice(first)
        XCTAssertEqual(state.hardware, .hw1)

        state.selectDevice(second)
        XCTAssertNil(state.hardware)
        state.record(deviceUUID: second, catalogKey: "x1-c582-hw2-p1-1.0.1-r001")
        XCTAssertEqual(state.hardware, .hw2)
        state.record(deviceUUID: second, catalogKey: nil)
        XCTAssertNil(state.hardware)
    }
}
