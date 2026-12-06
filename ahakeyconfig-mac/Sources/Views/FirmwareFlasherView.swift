import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AhaKeyConfigShared

struct FirmwareFlasherView: View {
    @ObservedObject var bleManager: AhaKeyBLEManager
    @StateObject private var flasher = AhaKeyFirmwareFlasher()
    @StateObject private var releases = FirmwareReleaseLibrary()
    @StateObject private var session: StudioInspectorSession
    @Environment(\.dismiss) private var dismiss
    @State private var acknowledgesPreparation = false
    @State private var flashPolicy: FirmwareFlashPolicy = .preserveDataFlash
    @State private var showsFlashConfirmation = false
    @State private var preparationError: String?

    init(bleManager: AhaKeyBLEManager) {
        self.bleManager = bleManager
        _session = StateObject(wrappedValue: StudioInspectorSession(bleManager: bleManager))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    releaseSection
                    firmwareSection
                    preparationSection
                    statusSection
                }
                .padding(24)
            }
            Divider()
            footer
        }
        .frame(width: 720, height: 680)
        .task {
            await releases.load()
            await releases.readIdentity(ble: bleManager, session: session)
        }
        .interactiveDismissDisabled(flasher.phase.isBusy || releases.isBusy)
        .onChange(of: bleManager.firmwarePreparation) { _ in
            guard !flasher.phase.isBusy else { return }
            acknowledgesPreparation = false
            showsFlashConfirmation = false
        }
        .alert(flashPolicy.title, isPresented: $showsFlashConfirmation) {
            Button("取消", role: .cancel) {}
            Button(NSLocalizedString(flashPolicy == .eraseDataFlash ? "清空并开始烧录" : "开始烧录", comment: ""), role: flashPolicy == .eraseDataFlash ? .destructive : nil) {
                guard canStartSelectedFirmware else { return }
                let hardware = bleManager.firmwarePreparation.hardwareForFlashing
                bleManager.disconnect()
                flasher.startFlashing(policy: flashPolicy, hardware: hardware)
            }
        } message: {
            Text(flashPolicy.explanation + "\n" + NSLocalizedString("确认固件文件及 SHA-256 无误，并确保烧录期间不会拔线或退出 App。", comment: "") +
                (flasher.expectedCatalogKey == nil ? "\n" + NSLocalizedString("此本地／工程 HEX 未关联可信发布目录，无法确认其适用版本，也不属于已验证的稳定恢复版本。", comment: "") : ""))
        }
    }

    private var releaseSection: some View {
        StudioInspectorSection {
            HStack {
                Label("可用版本", systemImage: "square.stack.3d.up").font(.headline)
                Spacer()
                Button("重新读取键盘") { Task { await releases.readIdentity(ble: bleManager, session: session) } }
                Button("刷新列表") { Task { await releases.refresh() } }.disabled(!releases.canRefresh)
            }
            .disabled(releases.isBusy || flasher.phase.isBusy || session.isBusy)
            Text(identityDescription).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            if releases.candidates.isEmpty {
                Text("暂无经过验证的公开固件版本。可保留当前固件；手动 HEX 仅用于已确认的测试或恢复。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if !releases.candidates.isEmpty && !hasCurrentCatalogReadback {
                Text("连接的键盘已改变，请重新读取后操作。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ForEach(releases.candidates, id: \.entry.key) { candidate in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(candidate.entry.displayName).font(.body.weight(.medium))
                        ForEach(candidate.badges.map(\.rawValue).sorted(), id: \.self) { badge in
                            Text(badgeTitle(badge)).font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        }
                        Spacer()
                        Button("选择此版本") { prepare(candidate) }
                            .disabled(!hasCurrentCatalogReadback || !candidate.canInstall || releases.isBusy || flasher.phase.isBusy || session.isBusy)
                    }
                    if case .desktopTooOld(let required) = candidate.compatibility {
                        Text(String(format: NSLocalizedString("需要客户端 %@ 或更新版本", comment: ""), required)).font(.caption).foregroundStyle(.orange)
                    }
                    ForEach(candidate.entry.limitations, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 4)
            }
            if releases.isBusy {
                if let progress = releases.downloadProgress { ProgressView(value: progress) }
                else { ProgressView().controlSize(.small) }
            }
            if let message = preparationError ?? releases.message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private var identityDescription: String {
        switch releases.decision.state {
        case .ready:
            guard case .key(let key) = releases.identity,
                  let hardware = FirmwareIdentityDisplay.hardwareRevision(catalogKey: key),
                  let firmware = FirmwareIdentityDisplay.label(catalogKey: key, statusVersion: nil) else {
                return NSLocalizedString("尚未读取当前设置", comment: "")
            }
            return String(format: NSLocalizedString("已读取当前设置：硬件 %@ · 固件 %@。", comment: ""),
                          hardware + ".0", firmware)
        case .legacy: return NSLocalizedString("当前为旧版固件。", comment: "")
        case .keyReadFailed: return NSLocalizedString("尚未读取到键盘版本，普通版本安装暂不可用。", comment: "")
        case .unknownKey: return NSLocalizedString("键盘版本尚未收录；可主动刷新版本列表。", comment: "")
        case .catalogUnavailable: return NSLocalizedString("固件目录暂不可用。", comment: "")
        case .desktopTooOld(let required): return String(format: NSLocalizedString("此固件需要客户端 %@ 或更新版本。", comment: ""), required)
        case .unsupportedHardware, .unsupportedVariant, .unsupportedProtocol: return NSLocalizedString("此固件与当前客户端不兼容。", comment: "")
        }
    }
    private func badgeTitle(_ value: String) -> String {
        switch value {
        case "recommended": return NSLocalizedString("推荐", comment: "")
        case "latest": return NSLocalizedString("最新", comment: "")
        case "stableRecovery": return NSLocalizedString("稳定恢复", comment: "")
        case "current": return NSLocalizedString("当前", comment: "")
        default: return value
        }
    }
    private func prepare(_ candidate: FirmwareInstallCandidate) {
        guard hasCurrentCatalogReadback else { return }
        acknowledgesPreparation = false; preparationError = nil
        Task {
            do {
                let url = try await releases.prepare(candidate)
                flasher.selectCatalogFirmware(at: url, candidate: candidate)
            } catch { preparationError = NSLocalizedString("固件准备失败，未访问设备。请重新选择或稍后重试。", comment: "") }
        }
    }

    private var hasCurrentCatalogReadback: Bool {
        releases.hasCurrentReadback(for: bleManager.firmwarePreparation)
    }

    private var canStartSelectedFirmware: Bool {
        guard !releases.isBusy, !session.isBusy, flasher.canStartFlashing,
              acknowledgesPreparation else { return false }
        guard let candidate = flasher.selectedCatalogCandidate else { return true }
        return hasCurrentCatalogReadback && FirmwareCandidateSelection.isCurrent(candidate, in: releases.candidates)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "memorychip")
                .font(.system(size: 28))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("AhaKey X1 固件升级")
                    .font(.title2.weight(.semibold))
                Text("CH582M · USB ISP")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("关闭") { dismiss() }
                .disabled(flasher.phase.isBusy || releases.isBusy)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var firmwareSection: some View {
        StudioInspectorSection {
            Label("固件文件", systemImage: "doc.badge.gearshape").font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                if let firmware = flasher.selectedFirmware {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(firmware.fileName)
                                .font(.system(.body, design: .monospaced).weight(.medium))
                                .textSelection(.enabled)
                            Text("\(firmware.formattedByteCount) · \(firmware.isBundled ? NSLocalizedString("App 内置版本", comment: "") : NSLocalizedString("自定义固件", comment: ""))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Label("文件格式已核对", systemImage: "checkmark.circle")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.green)
                    }
                    Text("SHA-256  \(firmware.sha256)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else if flasher.phase == .validating {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在检查 Intel HEX 结构和校验和…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("先选择上方版本；有明确测试或恢复需要时，也可手动选择 HEX。")
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button("选择 HEX…") { chooseFirmware() }
                    .disabled(flasher.phase.isBusy || releases.isBusy)
                    Button("使用内置工程固件") {
                        acknowledgesPreparation = false
                        flasher.selectBundledFirmware()
                    }
                    .disabled(flasher.phase.isBusy || releases.isBusy)
                }
                .buttonStyle(.bordered)

                if let message = flasher.runtimeVerificationMessage {
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                if flasher.phase == .awaitingRuntimeVerification {
                    Button("键盘已正常开机，重新连接核验") {
                        Task { await flasher.verifyRuntime(ble: bleManager, session: session) }
                    }
                    .disabled(session.isBusy)
                    .buttonStyle(.bordered)
                }
            }
            .padding(4)
        }
    }

    private var preparationSection: some View {
        StudioInspectorSection {
            Label("烧录准备", systemImage: "cable.connector").font(.headline)
            Picker("烧录方式", selection: $flashPolicy) {
                ForEach(FirmwareFlashPolicy.allCases) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            .pickerStyle(.segmented)
            .disabled(flasher.phase.isBusy)
            .onChange(of: flashPolicy) { _ in acknowledgesPreparation = false }
            Text(flashPolicy.explanation).font(.callout).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                let hardware = bleManager.firmwarePreparation.hardwareForFlashing
                if bleManager.firmwarePreparation.hardware == nil {
                    Text("硬件版本尚未确认，默认显示 HW1 步骤。HW2 请同时按住语音键和电源键。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                instructionRow(1, NSLocalizedString("拔掉键盘 USB，并关闭键盘电源。", comment: ""))
                instructionRow(2, hardware.holdInstruction, tip: hardware.preparationTip)
                instructionRow(3, "点击开始后，保持按键按下，再插入支持数据传输的 USB 线供电。")
                instructionRow(4, "App 检测到 CH582 并开始擦除后，即可松开按键。")

                Toggle(NSLocalizedString(flashPolicy == .eraseDataFlash ? "我已确认目标、固件及备份，允许清空键盘配置和蓝牙绑定。" : "我已确认目标、固件及备份，并核对目标固件的升级说明。", comment: ""), isOn: $acknowledgesPreparation)
                    .toggleStyle(.checkbox)
                    .disabled(flasher.phase.isBusy)
                    .padding(.top, 6)
            }
            .padding(4)
        }
    }

    private var statusSection: some View {
        StudioInspectorSection {
            Label("烧录状态", systemImage: "waveform.path.ecg").font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    phaseIcon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(flasher.phase.title)
                            .font(.headline)
                        if case .failed(let message) = flasher.phase {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                            if flasher.hasStartedDestructiveOperation {
                                Text("设备可能已被擦除；请保持 USB ISP 连接，确认固件有效后重新烧录。")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.orange)
                            }
                        } else if flasher.phase == .waitingForDevice {
                            Text("最长等待 180 秒；在检测和确认 CH582 之前不会擦除任何数据。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if flasher.phase.isDestructive {
                            Text("请勿拔线、关闭窗口或退出 App。")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                }

                if flasher.phase.isBusy || flasher.phase == .success {
                    if let progress = flasher.phase.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView()
                    }
                }

                if !flasher.logLines.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(flasher.logLines.enumerated()), id: \.offset) { index, line in
                                    Text(line)
                                        .font(.system(.caption2, design: .monospaced))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(index)
                                }
                            }
                            .padding(8)
                        }
                        .frame(height: 125)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                        .onChange(of: flasher.logLines.count) { count in
                            if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                        }
                    }
                }
            }
            .padding(4)
        }
    }

    private var footer: some View {
        HStack {
            Text("烧录工具：wchisp 0.3.0 · GPL-2.0")
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Spacer()
            if flasher.phase.canCancelSafely {
                Button("取消等待", role: .cancel) { flasher.cancelSafely() }
                    .buttonStyle(.bordered)
            }
            Button(flasher.phase.startButtonTitle) {
                showsFlashConfirmation = true
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canStartSelectedFirmware)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var phaseIcon: some View {
        switch flasher.phase {
        case .success:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
        case .erasingDataFlash, .erasingCodeFlash, .flashing:
            Image(systemName: "bolt.trianglebadge.exclamationmark.fill").foregroundStyle(.orange)
        default:
            Image(systemName: "circle.dotted").foregroundStyle(.blue)
        }
    }

    private func instructionRow(_ number: Int, _ text: String, tip: String? = nil) -> some View {
        HStack(alignment: tip == nil ? .top : .center, spacing: 10) {
            Text("\(number)")
                .font(.caption.bold())
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(NSLocalizedString(text, comment: ""))
                .font(.callout)
            if let tip {
                FirmwarePreparationTip(text: tip)
            }
        }
    }

    private func chooseFirmware() {
        let panel = NSOpenPanel()
        panel.title = NSLocalizedString("选择 AhaKey X1 Intel HEX 固件", comment: "")
        panel.message = NSLocalizedString("App 会先校验每条 Intel HEX 记录及 SHA-256；确认前不会访问设备。", comment: "")
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "hex") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        acknowledgesPreparation = false
        flasher.selectCustomFirmware(at: url) { descriptor in
            releases.matchingCandidate(sha256: descriptor.sha256, byteCount: descriptor.byteCount)
        }
    }
}

private struct FirmwarePreparationTip: View {
    let text: String
    @State private var presented = false
    @State private var iconHovered = false
    @State private var tipHovered = false
    @State private var dismissal: Task<Void, Never>?

    var body: some View {
        Button { presented.toggle() } label: {
            Image(systemName: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(text))
        .onHover { hovered in
            iconHovered = hovered
            updatePresentation()
        }
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                .padding(14)
                .frame(width: 320, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onHover { hovered in
                    tipHovered = hovered
                    updatePresentation()
                }
        }
        .onChange(of: text) { _ in
            dismissal?.cancel()
            presented = false
            iconHovered = false
            tipHovered = false
        }
        .onDisappear { dismissal?.cancel() }
    }

    private func updatePresentation() {
        dismissal?.cancel()
        if iconHovered || tipHovered {
            presented = true
        } else {
            // Allow the pointer to cross the gap between the icon and popover.
            dismissal = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 200_000_000) }
                catch { return }
                if !iconHovered && !tipHovered { presented = false }
            }
        }
    }
}
