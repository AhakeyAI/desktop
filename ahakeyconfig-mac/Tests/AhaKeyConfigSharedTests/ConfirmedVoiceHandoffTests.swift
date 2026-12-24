import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedVoiceHandoffTests: XCTestCase {
    private func snapshot(_ state: UInt8 = 2, f18: Bool = false) -> VoiceHandoffSnapshot {
        .init(onboardingState: state, keys: (0..<4).map { mode in
            .init(mode: UInt8(mode), keyIndex: 0, actionType: 0x73, action: Data([f18 || mode % 2 == 1 ? 0x6D : 0xE7]), description: Data("Voice\(mode)".utf8))
        })
    }
    func testGrantOnlyPermitsFourF18ActionsSaveAndSuppress() {
        let profile = FirmwareCapabilityProfile.catalogResponse(Data([0xAA, 0xBB, 0x9F, 0]) + Data(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + Data([0xCC, 0xDD]))
        for key in snapshot().desktopBindings {
            let request = OrdinaryKeyConfiguration.actionRequest(key)!
            XCTAssertTrue(ConfigurationCommandPolicy.permits(request, profile: profile, confirmedWrite: .voiceHandoff))
            var otherKey = request; otherKey[5] = 1
            XCTAssertFalse(ConfigurationCommandPolicy.permits(otherKey, profile: profile, confirmedWrite: .voiceHandoff))
            var otherAction = request; otherAction[6] = 0xE7
            XCTAssertFalse(ConfigurationCommandPolicy.permits(otherAction, profile: profile, confirmedWrite: .voiceHandoff))
        }
        XCTAssertTrue(ConfigurationCommandPolicy.permits(ConfirmedVoiceHandoff.suppressRequest, profile: profile, confirmedWrite: .voiceHandoff))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(ConfirmedVoiceHandoff.suppressRequest, profile: profile))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(ConfirmedVoiceHandoff.suppressRequest, profile: profile, confirmedWrite: .ordinaryKey))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(ConfirmedVoiceHandoff.suppressRequest, profile: nil, confirmedWrite: .voiceHandoff))
        XCTAssertFalse(ConfigurationCommandPolicy.permits(Data([0xAA, 0xBB, 0x96, 2, 0xCC, 0xDD]), profile: profile, confirmedWrite: .voiceHandoff))
    }
    @MainActor
    func testAlreadyPreparedDesktopChangesHostOnlyWithoutHardwareWrites() async throws {
        let baseline = snapshot(3, f18: true)
        var preparations = 0
        let result = try await ConfirmedVoiceHandoff.run(baseline: baseline, checkSession: {}, checkHostReady: {}, read: { baseline }, prepareHost: { preparations += 1 }, write: { _ in XCTFail("no hardware write") })
        XCTAssertTrue(result.isDesktopF18Confirmed); XCTAssertEqual(preparations, 1)
    }
    @MainActor
    func testPartialKeyOrSaveFailureNeverSuppresses() async {
        let baseline = snapshot()
        for failCommand: UInt8 in [0x73, 4] {
            var reads = 0, writes: [UInt8] = []
            do {
                _ = try await ConfirmedVoiceHandoff.run(baseline: baseline, checkSession: {}, checkHostReady: {}, read: { reads += 1; return baseline }, prepareHost: {}, write: { frame in
                    writes.append(frame[2]); if frame[2] == failCommand { throw CancellationError() }
                })
                XCTFail("failed stage")
            } catch { XCTAssertTrue(error is CancellationError) }
            XCTAssertFalse(writes.contains(0x96)); XCTAssertEqual(reads, 1)
        }
    }
}
