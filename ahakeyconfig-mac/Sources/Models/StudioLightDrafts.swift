import Foundation
import AhaKeyConfigShared

/// Reported values survive a lease ending; they never authorize a later write.
struct StudioLightDrafts: Codable {
    enum Target: Hashable, Codable {
        case brightness
        case effect(mode: UInt8, state: UInt8)

        func setting(_ value: UInt8) -> WS3DisplaySetting {
            switch self {
            case .brightness: return .brightness(value)
            case .effect(let mode, let state): return .singleLight(mode: mode, state: state, effect: value)
            }
        }

        func accepts(_ value: UInt8) -> Bool { setting(value).saveRequest != nil }
    }

    struct Fact: Equatable, Codable {
        let deviceID: String
        let value: UInt8
    }

    private(set) var facts: [Target: Fact] = [:]
    private(set) var drafts: [Target: UInt8] = [:]
    private(set) var unconfirmed: Set<Target> = []

    var dirtyTargets: Set<Target> {
        Set(drafts.compactMap { target, value in facts[target]?.value != value ? target : nil })
    }

    func isDirty(mode: UInt8) -> Bool {
        dirtyTargets.contains { target in
            switch target {
            case .brightness: return true
            case .effect(let itemMode, _): return itemMode == mode
            }
        }
    }

    func fact(for target: Target, deviceID: String?) -> Fact? {
        guard let deviceID, let fact = facts[target], fact.deviceID == deviceID else { return nil }
        return fact
    }

    /// One manual read should unblock a batch edited offline without scanning
    /// untouched states or changing the baselines of previously read edits.
    func missingPeerStates(for target: Target, deviceID: String) -> [UInt8] {
        guard case .effect(let mode, _) = target else { return [] }
        return dirtyTargets.compactMap { item -> UInt8? in
            guard case .effect(let otherMode, let state) = item, mode == otherMode,
                  item != target, fact(for: item, deviceID: deviceID) == nil else { return nil }
            return state
        }.sorted()
    }

    func permitsReadback(deviceID: String) -> Bool {
        !deviceID.isEmpty && unconfirmed.allSatisfy { facts[$0]?.deviceID == deviceID }
    }

    mutating func observe(_ target: Target, fact: Fact, preservingDraft: Bool = false) {
        let wasClean = drafts[target] == nil || drafts[target] == facts[target]?.value
        facts[target] = fact
        if wasClean && (!preservingDraft || drafts[target] == nil) { drafts[target] = fact.value }
    }

    mutating func observePreview(target: Target, selected: Fact, brightness: UInt8, request: WS3DisplayPreview) {
        let keep: Set<Target>
        switch request {
        case .brightness: keep = [.brightness]
        case .light: keep = [target, .brightness]
        case .stop: keep = []
        }
        observe(.brightness, fact: .init(deviceID: selected.deviceID, value: brightness), preservingDraft: keep.contains(.brightness))
        observe(target, fact: selected, preservingDraft: keep.contains(target))
    }

    mutating func edit(_ target: Target, value: UInt8) {
        guard target.accepts(value) else { return }
        if let fact = facts[target], !target.accepts(fact.value) { return }
        drafts[target] = value
    }

    mutating func adopt(_ target: Target) {
        drafts[target] = facts[target]?.value
    }

    mutating func markUnconfirmed(_ target: Target) { unconfirmed.insert(target) }

    mutating func confirm(_ target: Target, fact: Fact) {
        facts[target] = fact
        drafts[target] = fact.value
        unconfirmed.remove(target)
    }
}
