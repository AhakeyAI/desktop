import SwiftUI
import AhaKeyConfigShared

struct StudioLightInspectorView: View {
    @ObservedObject var model: StudioLightInspectorModel
    @ObservedObject var session: StudioInspectorSession
    @ObservedObject var presentation: StudioLCDInspectorModel
    let bleManager: AhaKeyBLEManager
    let mode: AhaKeyModeSlot
    let selectPreviewState: (UInt8) -> Void

    private var target: StudioLightDrafts.Target { model.showsMultitask ? .brightness : model.target(for: mode) }
    private var busy: Bool { model.isBusy || session.isBusy || presentation.isReading || presentation.isWriting }
    private var deviceID: String? { session.editingDeviceID ?? bleManager.deviceUUIDForDisplay }
    private var editable: Bool { fact(for: target).map { target.accepts($0.value) } ?? false }

    private func fact(for item: StudioLightDrafts.Target) -> StudioLightDrafts.Fact? {
        model.values.fact(for: item, deviceID: deviceID)
    }

    @State private var initializedPresentation = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker(NSLocalizedString("灯效范围", comment: ""), selection: Binding(get: { model.showsMultitask }, set: { value in
                initializedPresentation = true
                model.showsMultitask = value
                presentation.chooseMode(value ? .multi : .single)
            })) {
                Text(NSLocalizedString("单任务灯效", comment: "")).tag(false)
                Text(NSLocalizedString("多任务灯效", comment: "")).tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(busy)

            Text(NSLocalizedString("展示方式与 LCD 联动，写入后对本次连接生效。", comment: ""))
                .font(.caption).foregroundStyle(.secondary)
            if let message = presentation.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if model.showsMultitask {
                StudioMultitaskLightView(busy: busy, previewMultitask: { model.previewMultitask(ble: bleManager, session: session) },
                    mockStartedAt: model.multitaskPreviewStartedAt ?? model.multitaskDemoStartedAt)
            } else {
                StudioLightStateSelector(selectedState: model.selectedState,
                    dirtyStates: Set(IDEState.workflowOrder.compactMap { item in
                        let key = StudioLightDrafts.Target.effect(mode: UInt8(mode.rawValue), state: item.rawValue)
                        return model.values.dirtyTargets.contains(key) || model.values.unconfirmed.contains(key) ? item.rawValue : nil
                    }), enabled: !busy, select: { model.selectedState = $0 })

                HStack(spacing: 8) {
                    Text(readbackTitle).font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    refreshButton(for: target)
                }
                if model.values.unconfirmed.contains(target) {
                    Label("保存结果待确认，请重新读取后保存。", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange)
                }

                Text("选择灯效").font(.subheadline.weight(.semibold))
                StudioLightEffectPicker(selection: model.values.drafts[target].flatMap(LightEffectStyle.init(firmwareIndex:)),
                    enabled: !busy && editable,
                    previewEnabled: !busy && editable && fact(for: .brightness) != nil && model.values.drafts[.brightness] != nil,
                    select: { model.values.edit(target, value: $0.firmwareIndex) },
                    preview: { model.previewEffect($0, mode: mode, ble: bleManager, session: session) })
            }

            if model.isBusy { ProgressView("处理中…").controlSize(.small) }
            if model.showsError {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                    StudioFirmwareSupportMessage(message: model.message ?? NSLocalizedString("操作未完成，请重试。", comment: ""))
                }
                .font(.caption).foregroundStyle(.orange)
            }

            brightnessControls
        }
        .alert("键盘当前值已变化", isPresented: Binding(get: { model.batchConflict != nil }, set: { if !$0 { model.batchConflict = nil } }), presenting: model.batchConflict) { conflict in
            Button("确认修改") { model.writeChanges(mode: mode, ble: bleManager, session: session, confirmedPlan: conflict.plan) }
            Button("采用键盘当前值") { model.adoptBatchConflict(conflict) }
            Button("取消", role: .cancel) { model.batchConflict = nil }
        } message: { conflict in
            Text(conflict.plan.items.filter { conflict.changed.contains($0.target) }.map { item in
                String(format: NSLocalizedString("%@\n键盘当前：%@\n你的选择：%@", comment: ""), StudioLightInspectorModel.scopeTitle(item.target), label(item.baseline.value, target: item.target), label(item.desired, target: item.target))
            }.joined(separator: "\n\n"))
        }
        .onAppear {
            selectPreviewState(model.selectedState)
            if let chosen = presentation.modeDraft {
                model.showsMultitask = chosen == .multi
                initializedPresentation = true
            }
            if fact(for: target) == nil || fact(for: .brightness) == nil { readSelectedState() }
            else { readPresentation() }
        }
        .onReceive(model.readCompleted) { if !presentation.isWriting { readPresentation() } }
        .onChange(of: presentation.overview) { overview in
            guard !initializedPresentation, presentation.modeDraft == nil, let overview else { return }
            model.showsMultitask = overview.requestedMode == .multi
            initializedPresentation = true
        }
        .onChange(of: model.showsMultitask) { _ in resetSelectionFeedback() }
        .onChange(of: mode) { _ in resetSelectionFeedback() }
        .onChange(of: model.selectedState) { value in
            selectPreviewState(value)
            resetSelectionFeedback()
        }
        .onDisappear {
            if model.isReading || presentation.isReading { session.cancelCurrentOperation() }
            model.cancel(); presentation.cancelRead(); presentation.cancelWrite()
        }
    }

    private func readPresentation() {
        presentation.read(using: .production(ble: bleManager))
    }

    private var readbackTitle: String {
        if model.isBusy && fact(for: target) == nil { return NSLocalizedString("正在读取…", comment: "") }
        guard let fact = fact(for: target) else { return NSLocalizedString("尚未读取", comment: "") }
        return String(format: NSLocalizedString("已读取当前设置：%@", comment: ""), label(fact.value, target: target))
    }

    private var brightnessControls: some View {
        let item = StudioLightDrafts.Target.brightness
        let current = fact(for: item)
        let value = current.flatMap { _ in model.values.drafts[item] }
        let canEdit = current.map { item.accepts($0.value) } ?? false
        return VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.top, 2)
            HStack(spacing: 8) {
                Text(NSLocalizedString("全局亮度", comment: "")).font(.subheadline.weight(.semibold))
                if model.values.dirtyTargets.contains(item) { Circle().fill(Color.orange).frame(width: 5, height: 5).accessibilityLabel("未保存") }
                Spacer()
                Text(value.map { "\($0)%" } ?? "—").font(.caption.monospacedDigit())
                refreshButton(for: item)
            }
            Slider(value: Binding(get: { Double(value ?? 35) }, set: { model.values.edit(item, value: UInt8($0.rounded())) }), in: 1...100, step: 1)
                .disabled(busy || !canEdit).accessibilityLabel(NSLocalizedString("灯光亮度", comment: ""))
            if model.values.unconfirmed.contains(item) {
                Text("亮度保存结果待确认，请重新读取后保存。").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func refreshButton(for item: StudioLightDrafts.Target) -> some View {
        Button {
            model.run(target: item, ble: bleManager, session: session)
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .buttonStyle(.borderless)
        .disabled(busy)
        .help(Text("重新读取"))
        .accessibilityLabel(Text("重新读取"))
    }

    private func readSelectedState() {
        model.run(target: target, ble: bleManager, session: session)
    }

    private func resetSelectionFeedback() {
        model.clearFeedback()
        if fact(for: target) == nil { readSelectedState() }
    }

    private func label(_ value: UInt8, target: StudioLightDrafts.Target) -> String {
        if target == .brightness { return "\(value)%" }
        return LightEffectStyle(firmwareIndex: value)?.title ?? NSLocalizedString("未知灯效（只读）", comment: "")
    }
}

struct StudioLightInspectorActions: View {
    @ObservedObject var model: StudioLightInspectorModel
    @ObservedObject var session: StudioInspectorSession
    @ObservedObject var presentation: StudioLCDInspectorModel
    let bleManager: AhaKeyBLEManager
    let mode: AhaKeyModeSlot
    let write: () -> Void

    private var target: StudioLightDrafts.Target { model.showsMultitask ? .brightness : model.target(for: mode) }
    private var busy: Bool { model.isBusy || session.isBusy || presentation.isReading || presentation.isWriting }

    var body: some View {
        Group {
            if busy {
                Button("取消") {
                    if model.isReading || presentation.isReading { session.cancelCurrentOperation() }
                    model.cancel(); presentation.cancelRead(); presentation.cancelWrite()
                }
            } else {
                Button("停止") { model.run(target: target, ble: bleManager, session: session, preview: .stop) }
                    .help(NSLocalizedString("停止灯效预览", comment: ""))
            }
            Button(action: write) {
                StudioKeyboardWriteLabel(isReading: model.isReading || presentation.isReading, isBusy: false)
            }
                .buttonStyle(.borderedProminent)
                .help(model.pendingSummary(for: mode) + (presentation.modeDraft == nil ? "" : "\n" + NSLocalizedString("同时更新灯条和 LCD 展示方式", comment: "")))
                .disabled(busy || !model.canWrite(mode: mode, presentation: presentation))
        }.controlSize(.small)
    }
}
