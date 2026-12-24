import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedSideSwitchSettingTests: XCTestCase {
    private let factory: [SideSwitchReadback.Position] = [.init(bindType: 0, action: Data()), .init(bindType: 1, action: Data())]
    private let disabled = SideSwitchReadback.Position(bindType: 2, action: Data())
    private var custom: SideSwitchReadback.Position { .init(bindType: 3, action: Data([0x73, 2, 0xE3, 0x28])) }
    private func readback(_ positions: [SideSwitchReadback.Position], physical: UInt8 = 1) -> SideSwitchReadback {
        .init(physicalState: physical, positions: positions)
    }
    func testActionBoundsAndHeldModifierProtection() {
        XCTAssertFalse(SideSwitchBindingConfiguration.validAction(Data([0x73, 0])))
        XCTAssertFalse(SideSwitchBindingConfiguration.validAction(Data([0x73, 2, 0xE3])))
        XCTAssertFalse(SideSwitchBindingConfiguration.validAction(Data([0x73, 2, 0x28, 0x28])))
        XCTAssertFalse(SideSwitchBindingConfiguration.validAction(Data([0x74, 2, 1, 0xE3])))
        XCTAssertTrue(SideSwitchBindingConfiguration.validAction(Data([0x74, 4, 1, 0xE3, 4, 0])))
        XCTAssertTrue(SideSwitchBindingConfiguration.validAction(Data([0x74, 4, 1, 0xE3, 2, 0xE3])))
        XCTAssertFalse(SideSwitchBindingConfiguration.validAction(Data([0x74, 2, 2, 0xE3])))
        XCTAssertFalse(SideSwitchBindingConfiguration.validAction(Data([0x74, 2, 5, 0])))
        XCTAssertNil(SideSwitchBindingConfiguration.request(positions: [.init(bindType: 0, action: custom.action), disabled]))
        let maximum = Data([0x74, 50] + Array(repeating: [UInt8(3), UInt8(0xCC)], count: 25).flatMap { $0 })
        XCTAssertTrue(SideSwitchBindingConfiguration.validAction(maximum))
        XCTAssertNotNil(SideSwitchBindingConfiguration.request(positions: [.init(bindType: 3, action: maximum), disabled]))
        XCTAssertNil(SideSwitchBindingConfiguration.request(positions: [.init(bindType: 3, action: maximum), custom]))
    }
    @MainActor
    func testReadWriteAckReadIgnoresPhysicalMovementAndNoOp() async throws {
        let target = [custom, disabled]
        var reads = [readback(factory), readback(target, physical: 0)], events: [String] = []
        let actual = try await ConfirmedSideSwitchSetting.run(baseline: factory, target: target, checkSession: {}, read: {
            events.append("read"); return reads.removeFirst()
        }, write: { frame in events.append("97"); XCTAssertTrue(SideSwitchBindingConfiguration.validRequest(frame)) })
        XCTAssertEqual(actual.positions, target)
        XCTAssertEqual(events, ["read", "97", "read"])
        _ = try await ConfirmedSideSwitchSetting.run(baseline: factory, target: factory, checkSession: {}, read: { self.readback(self.factory) }, write: { _ in XCTFail("no-op") })
    }
}
