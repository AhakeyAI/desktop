import Foundation
import AhaKeyConfigShared

struct StudioInlineKeyTarget: Equatable {
    let mode: UInt8
    let index: UInt8
    var title: String { "Mode \(mode + 1) · Key \(index + 1)" }
}

struct StudioInlineKeyFact {
    let deviceID: String
    let value: OrdinaryKeyReadback
    var k1Route: K1OutputRoute? = nil

    /// A draft opened without a manual read is not proof of what's on the
    /// keyboard. Show differences before allowing the normal confirmed write.
    func reviewBeforeFirstWrite(_ draft: AhaKeyKeyDraft, target: StudioInlineKeyTarget) throws -> StudioInlineKeyConflict? {
        guard value.mode == target.mode, value.keyIndex == target.index,
              draft.role.rawValue == Int(target.index),
              let mode = AhaKeyModeSlot(rawValue: Int(target.mode)) else {
            throw ConfirmedOrdinaryKeySetting.Failure.mismatch
        }
        let desired: OrdinaryKeyReadback
        var route: K1OutputRoute?
        if k1Route != nil {
            let proposed = try StudioK1VoiceProposal.route(for: draft)
            route = proposed
            desired = StudioK1VoiceProposal.projection(proposed, mode: target.mode,
                description: try StudioK1VoiceProposal.description(for: draft))
        } else {
            // Confirming an existing global Consumer preset never writes a key.
            if draft.role == .voice && draft.voicePreset == .systemDictation { return nil }
            desired = try StudioKeyWriteProposal.make(key: draft, mode: mode)
        }
        guard desired != value || route != k1Route else { return nil }
        return .init(deviceID: deviceID, actual: value, desired: desired,
                     voiceDraft: draft.role == .voice ? draft : nil,
                     k1Route: k1Route, desiredK1Route: route)
    }
}

struct StudioInlineKeyConflict: Identifiable {
    let id = UUID()
    let deviceID: String
    let actual: OrdinaryKeyReadback
    let desired: OrdinaryKeyReadback
    var voiceDraft: AhaKeyKeyDraft? = nil
    var k1Route: K1OutputRoute? = nil
    var desiredK1Route: K1OutputRoute? = nil
}

/// Import losslessly representable actions, plus the firmware's unassigned
/// sentinel (type 0, no payload) as an empty shortcut. An explicit save uses
/// the writable empty-shortcut representation; the original fact remains the
/// exact preflight baseline.
/// Unknown and noncanonical actions stay visible as read-only facts.
extension StudioKeyWriteProposal {
    static func draft(from actual: OrdinaryKeyReadback, preserving original: AhaKeyKeyDraft) -> AhaKeyKeyDraft? {
        guard actual.keyIndex == UInt8(original.role.rawValue),
              let description = String(data: actual.description, encoding: .ascii) else { return nil }
        var result = original
        result.description = description
        result.macro = []
        switch actual.actionType {
        case 0:
            guard actual.action.isEmpty else { return nil }
            result.shortcut = ShortcutBinding(keyCode: 0)
        case 0x73:
            let codes = Array(actual.action)
            let modifiers = ShortcutModifier.displayOrder.filter { codes.contains($0.hidCode) }
            let keys = codes.filter { code in !modifiers.contains { $0.hidCode == code } }
            guard keys.count <= 1 else { return nil }
            result.shortcut = ShortcutBinding(modifiers: modifiers, keyCode: keys.first ?? 0)
        case 0x74:
            let bytes = Array(actual.action)
            guard !bytes.isEmpty, bytes.count.isMultiple(of: 2) else { return nil }
            for i in stride(from: 0, to: bytes.count, by: 2) {
                guard let action = MacroAction(rawValue: bytes[i]) else { return nil }
                result.macro.append(MacroStep(action: action, param: bytes[i + 1]))
            }
        default: return nil
        }
        let representable = actual.actionType == 0
            ? OrdinaryKeyReadback(mode: actual.mode, keyIndex: actual.keyIndex, actionType: 0x73,
                                  action: Data(), description: actual.description)
            : actual
        guard let mode = AhaKeyModeSlot(rawValue: Int(actual.mode)),
              (try? make(key: result, mode: mode)) == representable else { return nil }
        return result
    }

    static func actionSummary(_ value: OrdinaryKeyReadback) -> String {
        let action: String
        switch value.actionType {
        case 0: action = NSLocalizedString("无按键动作", comment: "")
        case 0x73:
            action = value.action.isEmpty ? NSLocalizedString("无按键动作", comment: "") : value.action.map { HIDUsage.name(for: $0) }.joined(separator: " + ")
        case 0x74:
            let bytes = Array(value.action)
            if bytes.count.isMultiple(of: 2) {
                action = stride(from: 0, to: bytes.count, by: 2).map { index in
                    guard let kind = MacroAction(rawValue: bytes[index]) else {
                        return String(format: "%02X %02X", bytes[index], bytes[index + 1])
                    }
                    return MacroStep(action: kind, param: bytes[index + 1]).displayLabel
                }.joined(separator: " → ")
            } else { action = bytes.map { String(format: "%02X", $0) }.joined(separator: " ") }
        default: action = NSLocalizedString("未识别动作，保留原数据", comment: "")
        }
        return action
    }

    static func summary(_ value: OrdinaryKeyReadback) -> String {
        actionSummary(value) + " · " + (String(data: value.description, encoding: .ascii) ?? value.description.map { String(format: "%02X", $0) }.joined())
    }
}

@MainActor
enum StudioInlineKeySave {
    enum Result {
        case saved(StudioInlineKeyFact)
        case unchanged(StudioInlineKeyFact)
        case readOnly(StudioInlineKeyFact)
        case conflict(StudioInlineKeyConflict)
    }

    /// A conflict is a pre-write result. Confirming it supplies the newly read
    /// baseline to another run; it never bypasses the next preflight read.
    static func run(session: StudioInspectorSession, baseline: StudioInlineKeyFact,
                    desired: OrdinaryKeyReadback,
                    read: (UInt8, UInt8) async throws -> OrdinaryKeyReadback,
                    save: (OrdinaryKeyReadback, OrdinaryKeyReadback, UInt64) async throws -> OrdinaryKeyReadback,
                    writeStarted: () -> Void,
                    validate: () async throws -> Void = {}) async throws -> Result {
        guard desired.mode == baseline.value.mode, desired.keyIndex == baseline.value.keyIndex,
              OrdinaryKeyConfiguration.valid(desired) else { throw ConfirmedOrdinaryKeySetting.Failure.invalidValue }
        return try await session.withConnection(expectedDeviceID: baseline.deviceID) { context in
            let actual = try await read(desired.mode, desired.keyIndex)
            guard actual.mode == desired.mode, actual.keyIndex == desired.keyIndex else {
                throw ConfirmedOrdinaryKeySetting.Failure.mismatch
            }
            guard let mode = AhaKeyModeSlot(rawValue: Int(actual.mode)),
                  let role = AhaKeyKeyRole(rawValue: Int(actual.keyIndex)),
                  StudioKeyWriteProposal.draft(from: actual, preserving: AhaKeyModeDraft.default(for: mode).key(for: role)) != nil else {
                return .readOnly(.init(deviceID: context.deviceID, value: actual))
            }
            guard actual == baseline.value else {
                return .conflict(.init(deviceID: context.deviceID, actual: actual, desired: desired))
            }
            try await validate()
            try Task.checkCancellation()
            if actual == desired { return .unchanged(.init(deviceID: context.deviceID, value: actual)) }
            writeStarted()
            let confirmed = try await save(actual, desired, context.generation)
            return .saved(.init(deviceID: context.deviceID, value: confirmed))
        }
    }
}
