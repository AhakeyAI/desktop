import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedOrdinaryKeySettingTests: XCTestCase {
    private func key(_ action: [UInt8] = [0x2A], description: String = "Backspace", index: UInt8 = 3) -> OrdinaryKeyReadback {
        .init(mode: 2, keyIndex: index, actionType: 0x73, action: Data(action), description: Data(description.utf8))
    }
    func testEncodingCapacityAndScopedGrant() {
        let k = key([0xE3, 0x28])
        let wire = OrdinaryKeyConfiguration.actionRequest(k)!
        XCTAssertEqual(wire, Data([0xAA, 0xBB, 0x73, 0x73, 2, 3, 0xE3, 0x28, 0xCC, 0xDD]))
        XCTAssertEqual(OrdinaryKeyConfiguration.descriptionRequest(key(description: "X")), Data([0xAA, 0xBB, 0x73, 0x75, 2, 3, 0x58, 0xCC, 0xDD]))
        let known = FirmwareCapabilityProfile.catalogResponse(Data([0xAA, 0xBB, 0x9F, 0]) + Data(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + Data([0xCC, 0xDD]))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(wire, profile: known))
        XCTAssertTrue(ConfigurationCommandPolicy.permits(wire, profile: known, confirmedWrite: .ordinaryKey))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(wire, profile: known, confirmedWrite: .sideSwitch))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(wire, profile: nil, confirmedWrite: .ordinaryKey))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x80, 0, 0xCC, 0xDD]), profile: known, confirmedWrite: .ordinaryKey))
        XCTAssertNil(OrdinaryKeyConfiguration.descriptionRequest(key(description: "中文")))
        XCTAssertNil(OrdinaryKeyConfiguration.descriptionRequest(key(description: "X ")))
        XCTAssertFalse(OrdinaryKeyConfiguration.valid(key(description: String(repeating: "X", count: 21))))
        let macro = Data(Array(repeating: [UInt8(3), 1], count: 25).flatMap { $0 })
        XCTAssertTrue(OrdinaryKeyConfiguration.valid(.init(mode: 2, keyIndex: 3, actionType: 0x74, action: macro, description: Data("XYZ".utf8))))
        XCTAssertFalse(OrdinaryKeyConfiguration.valid(.init(mode: 2, keyIndex: 3, actionType: 0x74, action: macro, description: Data("XYZW".utf8))))
        let boundary = Data(Array(repeating: [UInt8(3), 1], count: 26).flatMap { $0 })
        XCTAssertTrue(OrdinaryKeyConfiguration.valid(.init(mode: 2, keyIndex: 3, actionType: 0x74, action: boundary, description: Data([0x58]))))
        XCTAssertFalse(OrdinaryKeyConfiguration.valid(.init(mode: 2, keyIndex: 3, actionType: 0x74, action: boundary, description: Data([0x58, 0x59]))))
        XCTAssertTrue(OrdinaryKeyConfiguration.valid(key([])))
        var malformed = wire; malformed[4] = 4
        XCTAssertFalse(OrdinaryKeyConfiguration.validWriteRequest(malformed))
    }
    @MainActor
    func testSaveFailureAndMismatchDoNotConfirm() async {
        let baseline = key(), target = key([0x73])
        var reads = 0
        do {
            _ = try await ConfirmedOrdinaryKeySetting.run(baseline: baseline, target: target, checkSession: {}, read: { reads += 1; return baseline }, voiceState: { 2 }, write: { frame in if frame[2] == 4 { throw CancellationError() } })
            XCTFail("save failure")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(reads, 1)
        do {
            _ = try await ConfirmedOrdinaryKeySetting.run(baseline: baseline, target: target, checkSession: {}, read: { baseline }, voiceState: { 2 }, write: { _ in })
            XCTFail("ACK is not success")
        } catch { XCTAssertEqual(error as? ConfirmedOrdinaryKeySetting.Failure, .mismatch) }
    }
}
