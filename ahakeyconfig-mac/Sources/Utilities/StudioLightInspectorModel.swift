import Foundation
import Combine
import AhaKeyConfigShared

@MainActor
final class StudioLightInspectorModel: ObservableObject {
    struct Conflict: Identifiable {
        let id = UUID()
        let target: StudioLightDrafts.Target
        let actual: StudioLightDrafts.Fact
        let desired: UInt8
    }

    static let storageKey = "ahakey.studio.light.inspector.v1"
    private let defaults: UserDefaults
    private let persistenceKey: String
    @Published var values: StudioLightDrafts {
        didSet {
            if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: persistenceKey) }
        }
    }
    let writeCompleted = PassthroughSubject<(message: String, wrote: Bool), Never>()
    @Published var batchConflict: StudioInlineLightBatch.Conflict?
    @Published var showsMultitask = false {
        didSet { if showsMultitask { multitaskDemoStartedAt = Date().timeIntervalSince1970 } }
    }
    @Published private(set) var multitaskDemoStartedAt = Date().timeIntervalSince1970
    @Published private(set) var multitaskPreviewStartedAt: TimeInterval?
    @Published var selectedState: UInt8 = 0
    @Published private(set) var showsError = false
    @Published var message: String?
    @Published var conflict: Conflict?
    @Published private(set) var isBusy = false
    @Published private(set) var isReading = false
    private var operation: Task<Void, Never>?
    private var operationID: UUID?

    init(defaults: UserDefaults = .standard, scope: StudioDeviceScope? = nil) {
        self.defaults = defaults
        persistenceKey = scope?.key(Self.storageKey) ?? Self.storageKey
        values = defaults.data(forKey: persistenceKey).flatMap { try? JSONDecoder().decode(StudioLightDrafts.self, from: $0) } ?? .init()
    }

    func target(for mode: AhaKeyModeSlot) -> StudioLightDrafts.Target {
        showsMultitask ? .brightness : .effect(mode: UInt8(mode.rawValue), state: selectedState)
    }

    func readCurrentSettings(mode: AhaKeyModeSlot, ble: AhaKeyBLEManager,
                             session: StudioInspectorSession, presentation: StudioLCDInspectorModel) {
        guard !isBusy, !session.isBusy, !presentation.isReading, !presentation.isWriting else { return }
        presentation.invalidateFacts()
        run(target: target(for: mode), ble: ble, session: session, presentation: presentation)
    }

    func previewEffect(_ effect: LightEffectStyle, mode: AhaKeyModeSlot,
                       ble: AhaKeyBLEManager, session: StudioInspectorSession) {
        let selected = target(for: mode)
        guard !showsMultitask, !isBusy, !session.isBusy, effect != .off, let brightness = values.drafts[.brightness],
              let fact = values.facts[selected], selected.accepts(fact.value) else { return }
        values.edit(selected, value: effect.firmwareIndex)
        run(target: selected, ble: ble, session: session, preview: .light(effect: effect.firmwareIndex, brightness: brightness))
    }

    func multitaskPreviewDeviceID(session: StudioInspectorSession) -> String? {
        session.editingDeviceID ?? values.facts[.brightness]?.deviceID
    }

    func previewMultitask(ble: AhaKeyBLEManager, session: StudioInspectorSession) {
        guard let deviceID = multitaskPreviewDeviceID(session: session) else {
            showsError = true
            message = NSLocalizedString("请先读取键盘设置，再预览。", comment: "")
            return
        }
        perform(scope: NSLocalizedString("多任务灯效", comment: ""), session: session) {
            defer { self.multitaskPreviewStartedAt = nil }
            let access = StudioLCDInspectorModel.Access.production(ble: ble)
            let previousMode = await access.read()?.requestedMode
            var acquiredLease = false
            var previewFailure: Error?
            do { try await session.withConnection(expectedDeviceID: deviceID) { context in
                acquiredLease = true
                _ = try await ble.readWS3DisplayForEditing()
                try session.validate(context)
                let epoch = try ble.beginPresentationOperation()
                defer { ble.finishPresentationOperation(generation: epoch) }
                try await WS3MultitaskLightPreview.run(restoreMode: previousMode ?? .single, activate: { willChangeMode in
                    try await ConfirmedWS3Presentation.activate(.multi, generation: epoch,
                        checkSession: { try session.validate(context) },
                        willChangeMode: { try session.validate(context); willChangeMode() }, exchange: {
                            try await ble.exchangePresentation($0, generation: epoch)
                        })
                    self.multitaskPreviewStartedAt = Date().timeIntervalSince1970
                    self.message = NSLocalizedString("正在预览三个会话，约 10 秒后恢复。", comment: "")
                }, send: { command in
                    try session.validate(context)
                    let reply = try await ble.exchangePresentation(command.request!, generation: epoch)
                    try session.validate(context)
                    guard WS3PresentationAcknowledgement.parse(reply, for: command) == .received else {
                        throw WS3PresentationError.invalidReply
                    }
                }, cleanupFailed: { ble.poisonPresentationConnection(generation: epoch) })
            } } catch { previewFailure = error }
            if acquiredLease {
                try await Task { @MainActor in
                    try await StudioLightPreviewRestoration.run(mode: previousMode, deviceID: deviceID, access: access)
                }.value
            }
            if let previewFailure { throw previewFailure }
            self.message = NSLocalizedString("预览已结束，已交还后台；未保存设置。", comment: "")
        }
    }

    func cancel() {
        let wasReading = isReading
        operation?.cancel()
        if wasReading {
            operationID = nil; operation = nil; isBusy = false; isReading = false
        }
    }

    func clearFeedback() {
        conflict = nil
        batchConflict = nil
        message = nil
        showsError = false
    }

    func run(target: StudioLightDrafts.Target, ble: AhaKeyBLEManager, session: StudioInspectorSession,
             save: Bool = false, overwrite: Conflict? = nil, preview: WS3DisplayPreview? = nil,
             presentation: StudioLCDInspectorModel? = nil) {
        guard !isBusy, !session.isBusy else { return }
        let baseline = values.facts[target]
        let action: StudioInlineLightOperation.Action
        if save {
            guard let planned = StudioInlineLightOperation.saving(target: target, values: values,
                baselineOverride: overwrite?.actual, desiredOverride: overwrite?.desired) else { return }
            action = planned
        } else if let preview { action = .preview(preview) }
        else { action = .read }
        let deviceID = StudioInlineLightOperation.expectedDeviceID(for: action,
            cached: baseline?.deviceID ?? values.facts[.brightness]?.deviceID)
        let scope = preview == .stop ? NSLocalizedString("临时预览", comment: "") : Self.scopeTitle(target)
        perform(scope: scope, session: session, reading: !save && preview == nil) { [self] in
            var peerFacts: [StudioLightDrafts.Target: StudioLightDrafts.Fact] = [:]
            let result = try await StudioInlineLightOperation.run(target: target, action: action,
                session: session, expectedDeviceID: deviceID, read: { selected, context in
                    guard values.permitsReadback(deviceID: context.deviceID) else {
                        throw StudioInspectorSession.Failure.deviceChanged
                    }
                    let brightness = try await ble.readWS3BrightnessForEditing()
                    try session.validate(context)
                    let actual: UInt8
                    switch selected {
                    case .brightness: actual = brightness
                    case .effect(let mode, let state):
                        actual = try await ble.readWS3SingleLightForEditing(mode: mode, state: state).effect
                        if case .read = action {
                            for peer in values.missingPeerStates(for: selected, deviceID: context.deviceID) {
                                try session.validate(context)
                                let effect = try await ble.readWS3SingleLightForEditing(mode: mode, state: peer).effect
                                peerFacts[.effect(mode: mode, state: peer)] = .init(deviceID: context.deviceID, value: effect)
                            }
                        }
                    }
                    return .init(selected: .init(deviceID: context.deviceID, value: actual), brightness: brightness)
                }, save: { setting, actual, generation in
                    try await ble.saveWS3DisplaySetting(setting, baseline: actual, expectedGeneration: generation)
                }, preview: { request in
                    try await ble.previewWS3Display(request)
                }, writeStarted: { values.markUnconfirmed(target) })
            // Publish only after the lease's final device/generation check.
            switch result {
            case .read(let reading):
                try Task.checkCancellation()
                var updated = values
                updated.observe(.brightness, fact: .init(deviceID: reading.selected.deviceID, value: reading.brightness))
                updated.observe(target, fact: reading.selected)
                for (peer, fact) in peerFacts { updated.observe(peer, fact: fact) }
                values = updated
                message = NSLocalizedString("已读取当前设置。", comment: "")
                // The explicit read has returned the BLE lease. Only now can the
                // presentation owner report the current single/multitask mode.
                presentation?.read(using: .production(ble: ble))
            case .readOnly(let reading):
                showsError = true
                if let preview {
                    values.observePreview(target: target, selected: reading.selected, brightness: reading.brightness, request: preview)
                } else { observe(reading, target: target, preservingSelection: true) }
                message = NSLocalizedString("键盘当前值无法安全编辑，保持只读。", comment: "")
            case .conflict(let reading, let desired):
                observe(reading, target: target)
                conflict = Conflict(target: target, actual: reading.selected, desired: desired)
            case .saved(let reading, let wrote):
                observe(reading, target: target)
                if wrote || !values.unconfirmed.contains(target) { values.confirm(target, fact: reading.selected) }
                message = NSLocalizedString(wrote ? "已保存。" : "已是当前设置。", comment: "")
            case .previewed(let reading):
                if let preview {
                    values.observePreview(target: target, selected: reading.selected, brightness: reading.brightness, request: preview)
                }
                message = NSLocalizedString(preview == .stop ? "预览已停止。" : "已发送预览，约 10 秒后结束。", comment: "")
            }
        }
    }

    func writePlan(for mode: AhaKeyModeSlot) -> StudioLightWritePlan? {
        try? StudioLightWritePlan.make(mode: UInt8(mode.rawValue), values: values, brightnessOnly: showsMultitask)
    }

    func canWrite(mode: AhaKeyModeSlot, presentation: StudioLCDInspectorModel) -> Bool {
        guard let plan = writePlan(for: mode) else { return false }
        return !plan.items.isEmpty ||
            (presentation.modeDraft != nil && values.facts[.brightness]?.deviceID.isEmpty == false)
    }

    func writeChanges(mode: AhaKeyModeSlot, ble: AhaKeyBLEManager, session: StudioInspectorSession,
                      confirmedPlan: StudioLightWritePlan? = nil) {
        guard !isBusy, !session.isBusy,
              let plan = confirmedPlan ?? writePlan(for: mode), !plan.items.isEmpty else { return }
        let scope = plan.brightnessOnly ? NSLocalizedString("全局亮度", comment: "") : (AhaKeyModeSlot(rawValue: Int(plan.mode))?.title ?? "") + " · " + NSLocalizedString("灯条", comment: "")
        batchConflict = nil
        var attemptedWrite = false
        perform(scope: scope, session: session, failureContext: {
            attemptedWrite ? NSLocalizedString("部分修改可能已生效，草稿与待确认标记已保留；请重新核对后写入。", comment: "") : nil
        }) { [self] in
            let result = try await StudioInlineLightBatch.run(plan: plan, session: session, read: { plan, context in
                let currentBrightness = try await ble.readWS3BrightnessForEditing()
                let brightness = StudioLightDrafts.Fact(deviceID: context.deviceID, value: currentBrightness)
                var selected: [StudioLightDrafts.Target: StudioLightDrafts.Fact] = [:]
                for item in plan.items {
                    let value: UInt8
                    if item.target == .brightness { value = currentBrightness }
                    else { value = try await ble.readWS3SettingForEditing(item.target.setting(item.desired)) }
                    selected[item.target] = .init(deviceID: context.deviceID, value: value)
                }
                return .init(values: selected, brightness: brightness)
            }, save: { setting, baseline, generation in
                try await ble.saveWS3DisplaySetting(setting, baseline: baseline, expectedGeneration: generation)
            }, verify: { item, context in
                let value = try await ble.readWS3SettingForEditing(item.target.setting(item.desired))
                return .init(deviceID: context.deviceID, value: value)
            }, writeStarted: { target in attemptedWrite = true; values.markUnconfirmed(target) })
            switch result {
            case .readOnly(let reading):
                observeBatch(reading)
                showsError = true
                message = NSLocalizedString("键盘当前值无法安全编辑，保持只读。", comment: "")
            case .conflict(let conflict):
                observeBatch(conflict.reading)
                batchConflict = conflict
            case .completed(let reading, let writes):
                var updated = values
                updated.observe(.brightness, fact: reading.brightness)
                for item in plan.items { updated.confirm(item.target, fact: reading.values[item.target]!) }
                values = updated
                message = NSLocalizedString(writes > 0 ? (plan.brightnessOnly ? "全局亮度已写入，单任务灯效草稿保留。" : "已写入当前模式的灯条修改。") : "当前配置已核对一致，无需写入。", comment: "")
                let text = writes > 0
                    ? (plan.brightnessOnly ? NSLocalizedString("全局亮度已写入，单任务灯效草稿保留。", comment: "") : NSLocalizedString("本模式的灯效修改已写入；其他模式的灯效草稿保留。", comment: "")) +
                        (!plan.brightnessOnly && plan.items.contains(where: { $0.target == .brightness }) ? "\n" + NSLocalizedString("全局亮度修改已对全部模式生效。", comment: "") : "")
                    : NSLocalizedString("当前配置已核对一致，无需写入。", comment: "")
                writeCompleted.send((Self.receipt(scope: scope, text: text), writes > 0))
            }
        }
    }

    func adoptBatchConflict(_ conflict: StudioInlineLightBatch.Conflict) {
        for target in conflict.changed { values.adopt(target) }
        batchConflict = nil
    }

    func pendingSummary(for mode: AhaKeyModeSlot) -> String {
        guard let plan = writePlan(for: mode) else { return "" }
        return plan.items.map { item in
            let value = item.target == .brightness ? "\(item.desired)%" : (LightEffectStyle(firmwareIndex: item.desired)?.title ?? "")
            return Self.scopeTitle(item.target) + " · " + value
        }.joined(separator: "\n")
    }

    private func observeBatch(_ reading: StudioInlineLightBatch.Reading) {
        var updated = values
        updated.observe(.brightness, fact: reading.brightness, preservingDraft: reading.values[.brightness] != nil)
        for (target, fact) in reading.values { updated.observe(target, fact: fact, preservingDraft: true) }
        values = updated
    }

    private func perform(scope: String, session: StudioInspectorSession, reading: Bool = false, failureContext: (() -> String?)? = nil, body: @escaping @MainActor () async throws -> Void) {
        guard !isBusy, !session.isBusy else { return }
        isBusy = true
        isReading = reading
        showsError = false
        message = nil
        conflict = nil
        let id = UUID(); operationID = id
        operation = Task { @MainActor in
            defer {
                if operationID == id {
                    isReading = false; isBusy = false; operation = nil; operationID = nil
                }
            }
            do {
                try await body()
                if operationID == id, let currentMessage = message { message = Self.receipt(scope: scope, text: currentMessage) }
            } catch {
                guard operationID == id else { return }
                showsError = true
                let feedback: String
                switch error as? OLEDUploadError {
                case .unsupportedWS3Readback:
                    feedback = NSLocalizedString("当前固件未提供此灯效设置。", comment: "")
                default:
                    feedback = KeyboardSettingsFeedback.message(for: error)
                }
                let detail = [failureContext?(), feedback].compactMap { $0 }.joined(separator: "\n")
                message = Self.receipt(scope: scope, text: detail)
            }
        }
    }

    static func scopeTitle(_ target: StudioLightDrafts.Target) -> String {
        switch target {
        case .brightness: return NSLocalizedString("全局亮度", comment: "")
        case .effect(let mode, let state):
            guard let slot = AhaKeyModeSlot(rawValue: Int(mode)), let item = IDEState(rawValue: state) else {
                return NSLocalizedString("灯效", comment: "")
            }
            return slot.title + " · " + slot.name + " · " + item.shortLabel
        }
    }

    static func receipt(scope: String, text: String) -> String {
        String(format: NSLocalizedString("%@：%@", comment: ""), scope, text)
    }

    private func observe(_ reading: StudioInlineLightOperation.Reading, target: StudioLightDrafts.Target, preservingSelection: Bool = false) {
        values.observe(.brightness, fact: .init(deviceID: reading.selected.deviceID, value: reading.brightness))
        values.observe(target, fact: reading.selected, preservingDraft: preservingSelection)
    }
}

