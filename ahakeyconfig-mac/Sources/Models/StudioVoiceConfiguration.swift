import Foundation
import AhaKeyConfigShared

struct StudioVoiceReadOnlyBinding: Codable, Equatable {
    let mode: UInt8
    let actionType: UInt8
    let action: Data
    let description: Data
    init(_ value: OrdinaryKeyReadback) {
        mode = value.mode; actionType = value.actionType
        action = value.action; description = value.description
    }
    var value: OrdinaryKeyReadback {
        .init(mode: mode, keyIndex: 0, actionType: actionType, action: action, description: description)
    }
}

/// Applied host routes are stored separately from the editable canvas. This is
/// an installation preference, not a claim that a newly connected device has
/// the same bindings. Device writes still require a fresh identified lease.
struct StudioVoiceConfiguration: Codable, Equatable {
    struct Entry: Codable, Equatable {
        let mode: AhaKeyModeSlot
        var key: AhaKeyKeyDraft
        var readOnlyBinding: StudioVoiceReadOnlyBinding? = nil
        var explicitHostChoice: Bool? = nil
    }
    private(set) var version = 1
    private(set) var entries: [Entry]

    init(draft: AhaKeyStudioDraft, fallback: VoiceProcessingPolicy) {
        entries = AhaKeyModeSlot.allCases.map { mode in
            var key = draft.draft(for: mode).key(for: .voice)
            if key.voicePreset?.availableInV1 != true { key.voicePreset = .custom }
            key.voiceProcessingPolicy = key.voiceProcessingPolicy ?? fallback
            return Entry(mode: mode, key: key)
        }
    }

    var isValid: Bool {
        version == 1 && entries.count == 4 && Set(entries.map(\.mode)) == Set(AhaKeyModeSlot.allCases) &&
        entries.allSatisfy { entry in
            guard entry.key.role == .voice, let preset = entry.key.voicePreset, preset.availableInV1,
                  let policy = entry.key.voiceProcessingPolicy else { return false }
            if let readOnly = entry.readOnlyBinding {
                let raw = readOnly.value
                guard readOnly.mode == UInt8(entry.mode.rawValue),
                      preset == .custom || preset == .systemDictation,
                      raw.isKnownEditableAction, raw.description.count <= 20,
                      11 + raw.action.count + raw.description.count <= 64,
                      raw.actionType != 0 || raw.action.isEmpty else { return false }
            }
            return (200...2_000).contains(policy.longPressThresholdMs)
        }
    }

    func key(for mode: AhaKeyModeSlot) -> AhaKeyKeyDraft {
        entries.first { $0.mode == mode }!.key
    }

    func overlay(on original: AhaKeyStudioDraft) -> AhaKeyStudioDraft {
        var result = original
        for entry in entries {
            var mode = result.draft(for: entry.mode)
            mode.updateKey(entry.key)
            result.updateMode(mode)
        }
        return result
    }

    var routeDraft: AhaKeyStudioDraft { overlay(on: .default) }

    /// Resolve the same fallback the inspector displays and reject invalid host
    /// settings before any hardware write is attempted.
    func preparing(_ draft: AhaKeyKeyDraft, mode: AhaKeyModeSlot) throws -> AhaKeyKeyDraft {
        guard draft.role == .voice, let index = entries.firstIndex(where: { $0.mode == mode }) else {
            throw StudioVoiceConfigurationStore.Failure.invalidConfiguration
        }
        var key = draft
        if key.voicePreset?.availableInV1 != true { key.voicePreset = .custom }
        key.voiceProcessingPolicy = key.voiceProcessingPolicy ?? self.key(for: mode).voiceProcessingPolicy
        var next = self
        next.entries[index].key = key
        next.entries[index].readOnlyBinding = nil
        guard next.isValid else { throw StudioVoiceConfigurationStore.Failure.invalidConfiguration }
        return key
    }

    /// Legacy firmware confirms delivery only. This changes one host route,
    /// without manufacturing a hardware readback fact.
    func committingLegacyAcknowledgement(key: AhaKeyKeyDraft, mode: AhaKeyModeSlot) throws -> Self {
        let prepared = try preparing(key, mode: mode)
        var next = self
        let index = next.entries.firstIndex { $0.mode == mode }!
        next.entries[index].key = prepared
        next.entries[index].readOnlyBinding = nil
        next.entries[index].explicitHostChoice = true
        return next
    }

    func committing(key: AhaKeyKeyDraft, mode: AhaKeyModeSlot,
                    actual: OrdinaryKeyReadback) throws -> Self {
        let prepared = try preparing(key, mode: mode)
        guard actual.keyIndex == 0, actual.mode == UInt8(mode.rawValue),
              try StudioKeyWriteProposal.make(key: prepared, mode: mode) == actual else {
            throw ConfirmedOrdinaryKeySetting.Failure.mismatch
        }
        var next = self
        let index = next.entries.firstIndex { $0.mode == mode }!
        next.entries[index].key = prepared
        next.entries[index].readOnlyBinding = nil
        next.entries[index].explicitHostChoice = true
        return next
    }

    func readOnlyBinding(for mode: AhaKeyModeSlot) -> OrdinaryKeyReadback? {
        entries.first { $0.mode == mode }?.readOnlyBinding?.value
    }

    /// Only this mode changes. Other Consumer and ordinary routes remain
    /// independent; no all-mode legacy observation/import is performed.
    func committingK1(key: AhaKeyKeyDraft, mode: AhaKeyModeSlot,
                      route: K1OutputRoute, actual: OrdinaryKeyReadback) throws -> Self {
        let prepared = try preparing(key, mode: mode)
        guard try StudioK1VoiceProposal.route(for: prepared) == route,
              try StudioK1VoiceProposal.description(for: prepared) == actual.description,
              StudioK1VoiceProposal.projection(route, mode: UInt8(mode.rawValue), description: actual.description) == actual else {
            throw ConfirmedOrdinaryKeySetting.Failure.mismatch
        }
        var next = self
        let index = next.entries.firstIndex { $0.mode == mode }!
        next.entries[index].key = prepared; next.entries[index].readOnlyBinding = nil
        next.entries[index].explicitHostChoice = true
        return next
    }

    func observing(_ actual: VoiceHandoffSnapshot, consumer: Bool, excluding selected: AhaKeyModeSlot?) -> Self {
        var next = self
        for index in entries.indices where entries[index].mode != selected {
            let mode = entries[index].mode
            let raw = actual.keys[mode.rawValue]
            if var imported = importing(raw, preserving: entries[index].key) {
                if consumer { imported.voicePreset = .systemDictation }
                else if imported.voicePreset == .systemDictation { imported.voicePreset = .custom }
                next.entries[index].key = imported
                next.entries[index].readOnlyBinding = nil
            } else {
                // Store the actual opaque bytes separately. The editable key is
                // only a no-listener placeholder, never a confirmed old action.
                var placeholder = entries[index].key
                placeholder.voicePreset = consumer ? .systemDictation : .custom
                placeholder.shortcut = ShortcutBinding()
                placeholder.macro = []
                placeholder.description = String(data: raw.description, encoding: .ascii) ?? ""
                next.entries[index].key = placeholder
                next.entries[index].readOnlyBinding = .init(raw)
            }
        }
        return next
    }

    func importing(_ actual: OrdinaryKeyReadback, preserving original: AhaKeyKeyDraft) -> AhaKeyKeyDraft? {
        guard var key = StudioKeyWriteProposal.draft(from: actual, preserving: original) else { return nil }
        if original.role == .voice, let mode = AhaKeyModeSlot(rawValue: Int(actual.mode)) {
            let applied = self.key(for: mode)
            let expected = try? StudioKeyWriteProposal.make(key: applied, mode: mode)
            key.voicePreset = expected?.actionType == actual.actionType && expected?.action == actual.action ? applied.voicePreset : .custom
            key.voiceProcessingPolicy = applied.voiceProcessingPolicy
        }
        return key
    }

    func observingDeviceKey(_ actual: OrdinaryKeyReadback, route: K1OutputRoute?,
                            legacyConsumer: Bool, hasLocalHistory: Bool) -> Self? {
        guard actual.keyIndex == 0, let mode = AhaKeyModeSlot(rawValue: Int(actual.mode)),
              let index = entries.firstIndex(where: { $0.mode == mode }) else { return nil }
        let previous = entries[index].key
        let imported: AhaKeyKeyDraft?
        if let route {
            imported = StudioK1VoiceProposal.importing(route: route, actual: actual, configuration: self, preserving: previous)
        } else {
            imported = importing(actual, preserving: previous)
        }
        var next = self
        guard var key = imported else {
            var placeholder = previous
            placeholder.voicePreset = .custom
            placeholder.shortcut = ShortcutBinding()
            placeholder.macro = []
            placeholder.description = String(data: actual.description, encoding: .ascii) ?? ""
            next.entries[index].key = placeholder
            next.entries[index].readOnlyBinding = .init(actual)
            next.entries[index].explicitHostChoice = nil
            return next.isValid ? next : nil
        }
        if legacyConsumer {
            key.voicePreset = .systemDictation
        } else if key.voicePreset == .systemDictation && route == nil {
            key.voicePreset = .custom
        }
        // F18 identifies the transport. A cloud preference can only come from
        // this keyboard's own host settings.
        if !legacyConsumer, route?.kind != .consumer,
           actual.actionType == 0x73, actual.action == Data([HIDUsage.f18]),
           key.voicePreset == .custom, !hasLocalHistory || previous.voicePreset != .custom {
            key.voicePreset = .macOSNative
            key.voiceProcessingPolicy = .localDefault
        }
        let preservesExplicitChoice = entries[index].explicitHostChoice == true &&
            previous.voicePreset == key.voicePreset && previous.shortcut == key.shortcut &&
            previous.macro.flattenedBytes == key.macro.flattenedBytes
        // Earlier clients cached F19 readbacks as generic shortcuts even
        // when nobody chose raw F19. Use Cursor's Fn default in that case.
        if mode == .mode1, !legacyConsumer, route?.kind != .consumer,
           actual.actionType == 0x73, actual.action == Data([HIDUsage.f19]),
           key.voicePreset == .custom,
           !preservesExplicitChoice {
            key.voicePreset = .typeless
        }
        next.entries[index].key = key
        next.entries[index].readOnlyBinding = nil
        if !preservesExplicitChoice { next.entries[index].explicitHostChoice = nil }
        return next
    }

    /// A hardware read cannot confirm a pending host processing/preset choice.
    static func reconcileHardware(baseline old: AhaKeyStudioDraft, current: AhaKeyStudioDraft,
                                  actual: OrdinaryKeyReadback) -> AhaKeyStudioDraft {
        var result = StudioKeyWriteProposal.reconcile(baseline: old, current: current, actual: actual)
        if actual.keyIndex == 0, let mode = AhaKeyModeSlot(rawValue: Int(actual.mode)) {
            var draft = result.draft(for: mode)
            var key = draft.key(for: .voice)
            let previous = old.draft(for: mode).key(for: .voice)
            key.voicePreset = previous.voicePreset
            key.voiceProcessingPolicy = previous.voiceProcessingPolicy
            draft.updateKey(key); result.updateMode(draft)
        }
        return result
    }

    /// Corrupt applied data must not re-arm arbitrary canvas drafts.
    static func disabled(draft: AhaKeyStudioDraft, fallback: VoiceProcessingPolicy) -> Self {
        var value = Self(draft: draft, fallback: fallback)
        for index in value.entries.indices {
            value.entries[index].key.voicePreset = .custom
            value.entries[index].key.voiceProcessingPolicy = fallback
        }
        return value
    }
}

enum StudioVoiceConfigurationStore {
    enum Failure: Error, LocalizedError {
        case invalidConfiguration, invalidStoredConfiguration
        var errorDescription: String? {
            switch self {
            case .invalidConfiguration:
                return NSLocalizedString("语音配置无法校验，未启用本次改动；请重新读取并保存当前模式。", comment: "")
            case .invalidStoredConfiguration:
                return NSLocalizedString("已启用的语音配置无法读取，App 语音接管已暂停；请重新读取并保存当前模式。", comment: "")
            }
        }
    }
    static let storageKey = "ahakey.studio.voice.applied.v1"
    static let pendingGlobalKey = "ahakey.studio.voice.global.pending.v1"

    static func loadOrMigrate(draft: AhaKeyStudioDraft, fallback: VoiceProcessingPolicy,
                              defaults: UserDefaults = .standard, scope: StudioDeviceScope? = nil) throws -> StudioVoiceConfiguration {
        let key = scope?.key(storageKey) ?? storageKey
        if defaults.object(forKey: key) != nil {
            guard let data = defaults.data(forKey: key),
                  let value = try? JSONDecoder().decode(StudioVoiceConfiguration.self, from: data), value.isValid else {
                throw Failure.invalidStoredConfiguration
            }
            return value
        }
        let value = StudioVoiceConfiguration(draft: draft, fallback: fallback)
        try save(value, defaults: defaults, scope: scope)
        return value
    }

    static func save(_ value: StudioVoiceConfiguration, defaults: UserDefaults = .standard, scope: StudioDeviceScope? = nil) throws {
        guard value.isValid else { throw Failure.invalidConfiguration }
        defaults.set(try JSONEncoder().encode(value), forKey: scope?.key(storageKey) ?? storageKey)
    }
}
