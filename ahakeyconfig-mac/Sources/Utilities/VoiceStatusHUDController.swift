import AppKit
import SwiftUI

@MainActor
final class VoiceStatusHUDController {
    static let shared = VoiceStatusHUDController()

    private var panel: NSPanel?
    private let makePanel: @MainActor () -> NSPanel
    private var hostingView: NSHostingView<VoiceStatusHUDView>?
    private var hideWorkItem: DispatchWorkItem?
    private var pendingOffer: ((Bool) -> Void)?
    private var voiceVisible = false
    private var hideGeneration = UUID()

    /// Voice always takes priority. Offers wait until recording/processing ends.
    func offerCodexApproval(_ completion: @escaping (Bool) -> Void) {
        if pendingOffer == nil { pendingOffer = completion }
        refreshPendingOffer()
    }

    func refreshPendingOffer() {
        if !voiceVisible { displayOffer() }
    }

    private func displayOffer() {
        guard pendingOffer != nil, !voiceVisible else { return }
        hideWorkItem?.cancel()
        let panel = ensurePanel()
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = InteractiveHUDHostingView(rootView: CodexApprovalOfferView { [weak self] accept in
            guard let self else { return }
            let action = self.pendingOffer
            self.pendingOffer = nil
            self.panel?.orderOut(nil)
            action?(accept)
        })
        panel.setContentSize(NSSize(width: 390, height: 150))
        position(panel)
        panel.orderFrontRegardless()
    }

    init(makePanel: @escaping @MainActor () -> NSPanel = {
        NonActivatingVoiceHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 58),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    }) { self.makePanel = makePanel }

    /// Build the hidden UI at app startup, without opening the microphone or
    /// stealing focus on the user's first physical press.
    func prepare() {
        guard hostingView == nil else { return }
        let host = NSHostingView(rootView: VoiceStatusHUDView(state: .done))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 58)
        hostingView = host
        ensurePanel().contentView = host
    }

    func show(_ state: VoiceStatusHUDState, autoHideAfter delay: TimeInterval? = nil,
              copyTranscript: (() -> Bool)? = nil) {
        hideWorkItem?.cancel()
        hideGeneration = UUID()
        voiceVisible = true
        prepare()
        hostingView?.rootView = VoiceStatusHUDView(state: state)

        let panel = ensurePanel()
        if state.kind == .copyable, let copyTranscript {
            panel.contentView = InteractiveHUDHostingView(rootView: VoiceTranscriptCopyView(state: state,
                copy: { [weak self] in if copyTranscript() { self?.hide() } },
                close: { [weak self] in self?.hide() }))
            panel.ignoresMouseEvents = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.setContentSize(state.contentSize)
            position(panel)
            panel.orderFrontRegardless()
            return
        }
        panel.contentView = hostingView
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.ignoresMouseEvents = true
        if !panel.isVisible || panel.frame.size != state.contentSize {
            panel.setContentSize(state.contentSize)
            position(panel)
        }
        panel.orderFrontRegardless()

        if let delay {
            let generation = hideGeneration
            let workItem = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    guard let self, self.hideGeneration == generation else { return }
                    self.hide()
                }
            }
            hideWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
        }
    }

    func hide() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        hideGeneration = UUID()
        voiceVisible = false
        panel?.orderOut(nil)
        displayOffer()
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }

        let panel = makePanel()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        self.panel = panel
        return panel
    }

    private func position(_ panel: NSPanel) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = panel.frame.size
        let x = visibleFrame.midX - size.width / 2
        let y = visibleFrame.minY + 44
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

final class NonActivatingVoiceHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The prompt must accept a click while another app remains active. It never
/// becomes key, so choosing an option does not move the user's text focus.
private final class InteractiveHUDHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct VoiceStatusHUDState: Equatable {
    enum Kind {
        case recording
        case processing
        case success
        case warning
        case copyable
    }

    let kind: Kind
    let title: String
    let subtitle: String
    var transcript: String = ""
    static let secondaryFontSize: CGFloat = 11

    var contentSize: NSSize {
        guard !transcript.isEmpty else { return NSSize(width: 360, height: 58) }
        // Keep the original capsule width. Grow upward only as wrapped text
        // needs more room, capped at three lines so it cannot cover the app.
        let font = NSFont.systemFont(ofSize: Self.secondaryFontSize)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let bounds = (transcript as NSString).boundingRect(
            with: NSSize(width: 292, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font])
        if kind == .copyable {
            let preview = min(max(lineHeight, ceil(bounds.height)), lineHeight * 6)
            return NSSize(width: 360, height: 94 + preview + (subtitle.isEmpty ? 0 : 30))
        }
        let textHeight = min(max(lineHeight, ceil(bounds.height)), lineHeight * 3)
        return NSSize(width: 360, height: 62 + textHeight)
    }

    func showingTranscript(_ text: String) -> Self {
        var state = self
        state.transcript = text
        return state
    }

    static let recording = VoiceStatusHUDState(kind: .recording, title: NSLocalizedString("录音中", comment: ""), subtitle: NSLocalizedString("再次按语音键结束", comment: ""))
    static let starting = VoiceStatusHUDState(kind: .processing, title: NSLocalizedString("正在启动麦克风", comment: ""), subtitle: NSLocalizedString("就绪后说话，再按可取消", comment: ""))
    static let recognizing = VoiceStatusHUDState(kind: .processing, title: NSLocalizedString("本地识别中", comment: ""), subtitle: NSLocalizedString("正在整理语音文本", comment: ""))
    static let ahaType = VoiceStatusHUDState(kind: .processing, title: NSLocalizedString("AhaType 整理中", comment: ""), subtitle: NSLocalizedString("云端正在优化文本", comment: ""))
    static let pasting = VoiceStatusHUDState(kind: .processing, title: NSLocalizedString("准备粘贴", comment: ""), subtitle: NSLocalizedString("正在写入当前光标", comment: ""))
    static let done = VoiceStatusHUDState(kind: .success, title: NSLocalizedString("已发送粘贴", comment: ""), subtitle: NSLocalizedString("语音文本已完成", comment: ""))
    static func rawWritten(reason: String) -> Self {
        .init(kind: .warning, title: NSLocalizedString("已发送原文粘贴", comment: ""), subtitle: reason)
    }
    static let empty = VoiceStatusHUDState(kind: .warning, title: NSLocalizedString("未识别到内容", comment: ""), subtitle: NSLocalizedString("请靠近麦克风重试", comment: ""))
    static func copyable(_ transcript: String, note: String?) -> Self {
        .init(kind: .copyable, title: NSLocalizedString("复制最后的转写", comment: ""),
              subtitle: note ?? "", transcript: transcript)
    }
}

private struct VoiceTranscriptCopyView: View {
    let state: VoiceStatusHUDState
    let copy: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Label(state.title, systemImage: "info.circle")
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .trailing) {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text("关闭"))
                }
            if !state.subtitle.isEmpty {
                Text(state.subtitle)
                    .font(.system(size: VoiceStatusHUDState.secondaryFontSize))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            ScrollView {
                Text(state.transcript)
                    .font(.system(size: VoiceStatusHUDState.secondaryFontSize))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("复制", action: copy)
                .controlSize(.small)
        }
        .padding(12)
        .frame(width: state.contentSize.width, height: state.contentSize.height)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.primary.opacity(0.12)))
    }
}

private struct VoiceStatusHUDView: View {
    let state: VoiceStatusHUDState

    var body: some View {
        HStack(spacing: 12) {
            indicator
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(state.subtitle)
                    .font(.system(size: VoiceStatusHUDState.secondaryFontSize, weight: .regular))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                if !state.transcript.isEmpty {
                    Text(state.transcript)
                        .font(.system(size: VoiceStatusHUDState.secondaryFontSize, weight: .regular))
                        .foregroundColor(.primary)
                        .lineLimit(3)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(width: state.contentSize.width, height: state.contentSize.height)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var indicator: some View {
        switch state.kind {
        case .recording:
            ZStack {
                Circle()
                    .fill(Color.red.opacity(0.16))
                Circle()
                    .fill(Color.red)
                    .frame(width: 10, height: 10)
            }
        case .processing:
            ProgressView()
                .controlSize(.small)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.green)
        case .warning, .copyable:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundColor(.orange)
        }
    }
}


private struct CodexApprovalOfferView: View {
    let resolve: (Bool) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(NSLocalizedString("允许拨杆管理 Codex？", comment: ""), systemImage: "checkmark.shield")
                .font(.system(size: 14, weight: .semibold))
            Text(NSLocalizedString("管理本机已识别的 Codex 桌面会话。自动档完全访问，手动档请求批准；下一轮生效。断连或停止后台时恢复原权限。", comment: ""))
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("暂不接管") { resolve(false) }
                Spacer()
                Button("允许拨杆管理") { resolve(true) }.buttonStyle(.borderedProminent)
            }.controlSize(.small)
        }
        .padding(16).frame(width: 390, height: 150)
        .background(RoundedRectangle(cornerRadius: 22).fill(Color(nsColor: .windowBackgroundColor)))
    }
}
