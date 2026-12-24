import Combine
import Foundation

/// SwiftUI retains this initializer's result for the lifetime of one workspace.
/// Edits, hardware confirmations and voice handoffs still update the view's live state.
final class StudioWorkspaceSeed: ObservableObject {
    let scope: StudioDeviceScope
    let voice: StudioVoiceConfiguration
    let voiceError: String?
    let history: StudioKeyBaselines
    let baseline: AhaKeyStudioDraft
    let draft: AhaKeyStudioDraft
    let names: [Int: String]

    init(scope: StudioDeviceScope, defaults: UserDefaults = .standard) {
        self.scope = scope
        let savedDraft = AhaKeyStudioStore.load(from: defaults, scope: scope)
        let applied: StudioVoiceConfiguration
        do {
            applied = try StudioVoiceConfigurationStore.loadOrMigrate(
                draft: .default, fallback: .localDefault, defaults: defaults, scope: scope)
            voiceError = nil
        } catch {
            applied = .disabled(draft: .default, fallback: .localDefault)
            voiceError = error.localizedDescription
        }
        voice = applied
        history = StudioKeyBaselines.load(from: defaults, scope: scope)
        let synced = AhaKeyStudioStore.loadSynced(from: defaults, scope: scope)
        baseline = history.overlay(on: synced ?? applied.overlay(on: .default), deviceID: scope.deviceID)
        var editable = savedDraft ?? baseline
        for slot in AhaKeyModeSlot.allCases {
            var mode = editable.draft(for: slot)
            var key = mode.key(for: .voice)
            if key.voicePreset?.availableInV1 != true { key.voicePreset = .custom }
            key.voiceProcessingPolicy = key.voiceProcessingPolicy ?? applied.key(for: slot).voiceProcessingPolicy
            mode.updateKey(key)
            editable.updateMode(mode)
        }
        draft = editable
        names = AhaKeyModeNameStore.load(from: defaults, scope: scope)
    }
}
