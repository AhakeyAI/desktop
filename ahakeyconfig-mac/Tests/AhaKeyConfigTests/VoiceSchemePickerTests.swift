import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class VoiceSchemePickerTests: XCTestCase {
    private let policy = VoiceProcessingPolicy(shortPressAhaType: false, longPressAhaType: false, longPressThresholdMs: 500)
    private func snapshot(_ draft: AhaKeyStudioDraft, state: UInt8) throws -> VoiceHandoffSnapshot {
        .init(onboardingState: state, keys: try AhaKeyModeSlot.allCases.map {
            try StudioKeyWriteProposal.make(key: draft.draft(for: $0).key(for: .voice), mode: $0)
        })
    }

    func testPickerGroupsF18TranscriptionUnderAhaTypeWithoutReinterpretingOldProfiles() throws {
        XCTAssertEqual(VoicePreset.visibleCases, [.systemDictation, .ahaTypeCloud, .custom])
        XCTAssertFalse(VoicePreset.systemDictation.usesAppTranscription)
        XCTAssertTrue(VoicePreset.ahaTypeCloud.usesAppTranscription)
        let old = try JSONDecoder().decode(VoicePreset.self, from: Data("\"macOSNative\"".utf8))
        XCTAssertEqual(old, .macOSNative)
        XCTAssertTrue(old.usesAppTranscription)
        XCTAssertEqual(old.pickerCategory, .ahaTypeCloud)
        XCTAssertEqual(old.title, VoicePreset.ahaTypeCloud.title)
        XCTAssertEqual(VoicePreset.typeless.pickerCategory, .custom)
        XCTAssertEqual(VoicePreset.wechat.pickerCategory, .custom)
        var key = AhaKeyStudioDraft.default.draft(for: .mode0).key(for: .voice)
        XCTAssertEqual(key.displaySummary, "Consumer Voice")
        key.voicePreset = old
        key.shortcut = old.defaultBinding
        XCTAssertEqual(key.displaySummary, "F18")
        key.voicePreset = .typeless
        key.shortcut = VoicePreset.typeless.defaultBinding
        XCTAssertEqual(key.displaySummary, "F19")
    }
    func testOpaqueOtherModeNeverKeepsStaleAppRouteAndPreservesActualReadOnlyBytes() throws {
        let before = StudioVoiceConfiguration(draft: .legacyAppVoice, fallback: policy)
        var selected = before.key(for: .mode2); selected.voicePreset = .ahaTypeCloud
        selected = try before.preparing(selected, mode: .mode2)
        var keys = try snapshot(before.routeDraft, state: 3).keys
        let raw = OrdinaryKeyReadback(mode: 0, keyIndex: 0, actionType: 0x73,
            action: Data([HIDUsage.enter, HIDUsage.leftGUI]), description: Data("External".utf8))
        keys[0] = raw
        let actual = VoiceHandoffSnapshot(onboardingState: 3, keys: keys)
        let after = try before.afterGlobalExit(key: selected, mode: .mode2, actual: actual)
        XCTAssertEqual(after.key(for: .mode0).voicePreset, .custom)
        XCTAssertEqual(after.readOnlyBinding(for: .mode0), raw)
        XCTAssertTrue(VoiceRelayService.buildRoutes(from: after.routeDraft).allSatisfy { $0.mode != .mode0 })
        XCTAssertTrue(after.isValid)
        let restored = try JSONDecoder().decode(StudioVoiceConfiguration.self, from: JSONEncoder().encode(after))
        XCTAssertEqual(restored.readOnlyBinding(for: .mode0), raw)
        let consumer = try before.confirmingConsumer(.init(onboardingState: 2, keys: keys))
        XCTAssertEqual(consumer.readOnlyBinding(for: .mode0), raw)
        XCTAssertNotEqual(consumer.key(for: .mode0).shortcut, before.key(for: .mode0).shortcut)
        XCTAssertTrue(consumer.isValid)
    }
}
