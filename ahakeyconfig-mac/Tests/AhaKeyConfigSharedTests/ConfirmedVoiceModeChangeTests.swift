import XCTest
@testable import AhaKeyConfigShared

final class ConfirmedVoiceModeChangeTests: XCTestCase {
    private func snapshot(_ state: UInt8 = 2) -> VoiceHandoffSnapshot {
        .init(onboardingState: state, keys: (0..<4).map {
            .init(mode: UInt8($0), keyIndex: 0, actionType: 0x73, action: Data([0x3A + UInt8($0)]), description: Data("Voice\($0)".utf8))
        })
    }
    private func replacing(_ value: VoiceHandoffSnapshot, with target: OrdinaryKeyReadback, state: UInt8? = nil) -> VoiceHandoffSnapshot {
        var keys = value.keys; keys[Int(target.mode)] = target
        return .init(onboardingState: state ?? value.onboardingState, keys: keys)
    }
    private var target: OrdinaryKeyReadback {
        .init(mode: 2, keyIndex: 0, actionType: 0x73, action: Data([0xE3, 0x28]), description: Data("Custom".utf8))
    }

    @MainActor
    func testChangesOnlySelectedKeyBeforeGlobalExitAndChecksAllBindings() async throws {
        let before = snapshot(), staged = replacing(snapshot(), with: target)
        let final = replacing(staged, with: target, state: 3)
        var reads = [before, staged, final], events: [String] = [], frames: [Data] = []
        let result = try await ConfirmedVoiceModeChange.run(baseline: before, target: target,
            checkSession: {}, checkHostReady: {}, read: { events.append("read"); return reads.removeFirst() },
            validateCurrentKey: { _ in }, prepareHost: { events.append("host") }, write: {
                frames.append($0); events.append($0[2] == 0x73 ? "key\($0[4])" : "cmd\($0[2])")
            })
        XCTAssertEqual(result, final)
        XCTAssertEqual(events, ["read", "key2", "key2", "cmd4", "read", "host", "cmd150", "read"])
        XCTAssertTrue(frames.filter { $0[2] == 0x73 }.allSatisfy { $0[4] == 2 && $0[5] == 0 })
        for mode in [0, 1, 3] { XCTAssertEqual(final.keys[mode], before.keys[mode]) }
    }

    @MainActor
    func testSuppressAckDoesNotReplaceOwnershipReadback() async {
        let before = snapshot(), staged = replacing(before, with: target)
        var reads = [before, staged, staged]
        do {
            _ = try await ConfirmedVoiceModeChange.run(baseline: before, target: target,
                checkSession: {}, checkHostReady: {}, read: { reads.removeFirst() }, validateCurrentKey: { _ in }, prepareHost: {}, write: { _ in })
            XCTFail("must reject")
        } catch { XCTAssertEqual(error as? ConfirmedVoiceHandoff.Failure, .ownershipMismatch) }
    }
}
