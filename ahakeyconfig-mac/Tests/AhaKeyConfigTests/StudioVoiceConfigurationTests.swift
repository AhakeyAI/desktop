import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class StudioVoiceConfigurationTests: XCTestCase {
    private let policy = VoiceProcessingPolicy(shortPressAhaType: true, longPressAhaType: false, longPressThresholdMs: 500)

    private var suites: [String] = []
    private func defaults() -> UserDefaults {
        let suite = "StudioVoiceConfigurationTests.\(UUID())"
        suites.append(suite)
        return UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        super.tearDown()
    }

    func testMigrationFreezesLegacySettingsAndLaterDraftCannotRearmRoutes() throws {
        let preferences = defaults()
        let original = AhaKeyStudioDraft.legacyAppVoice
        let applied = try StudioVoiceConfigurationStore.loadOrMigrate(draft: original, fallback: policy, defaults: preferences)
        var pending = original
        var mode = pending.draft(for: .mode2)
        var voice = mode.key(for: .voice)
        voice.voicePreset = .custom
        voice.shortcut = ShortcutBinding(modifiers: [.command], keyCode: HIDUsage.enter)
        voice.voiceProcessingPolicy = .init(shortPressAhaType: false, longPressAhaType: true, longPressThresholdMs: 900)
        mode.updateKey(voice); pending.updateMode(mode)
        let restarted = try StudioVoiceConfigurationStore.loadOrMigrate(draft: pending,
            fallback: .init(shortPressAhaType: false, longPressAhaType: true, longPressThresholdMs: 700), defaults: preferences)
        XCTAssertEqual(restarted, applied)
        XCTAssertEqual(restarted.key(for: .mode2).voiceProcessingPolicy, policy)
        XCTAssertEqual(VoiceRelayService.buildRoutes(from: restarted.routeDraft), VoiceRelayService.buildRoutes(from: applied.routeDraft))
    }
}
