import AppKit
import SwiftUI

enum GuidedSystemPermission: String, CaseIterable, Identifiable {
    case accessibility, inputMonitoring
    var id: String { rawValue }
    var title: String {
        NSLocalizedString(self == .accessibility ? "辅助功能" : "输入监控", comment: "")
    }
    var settingsURL: URL {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?" +
            (self == .accessibility ? "Privacy_Accessibility" : "Privacy_ListenEvent"))!
    }
    var purpose: String {
        self == .accessibility
            ? NSLocalizedString("用于将语音键转换为 Fn/Globe，并把转写文字写入当前应用。", comment: "")
            : NSLocalizedString("用于在后台识别键盘的实体语音键。", comment: "")
    }
    func granted(in snapshot: SystemPermissionSnapshot?) -> Bool {
        self == .accessibility ? snapshot?.accessibility == true : snapshot?.inputMonitoring == true
    }
}

private enum CurrentPermissionApplication {
    static var name: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.bundleURL.deletingPathExtension().lastPathComponent
    }
    static var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }
    static var icon: NSImage {
        if let url = Bundle.main.url(forResource: "AhaKeyConfig", withExtension: "icns"),
           let image = NSImage(contentsOf: url) { return image }
        return NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    }
}

struct PermissionApplicationIdentityCard: View {
    @ObservedObject private var probe = SystemPermissionProbe.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(NSLocalizedString("正在为这份应用检查权限", comment: ""), systemImage: "app.badge.checkmark")
                .font(.callout.weight(.semibold))
            Text(CurrentPermissionApplication.name + " · " + CurrentPermissionApplication.version)
                .font(.callout).textSelection(.enabled)
            Text(Bundle.main.bundlePath).font(.caption2).foregroundStyle(.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Text(NSLocalizedString("系统设置中的应用名称、图标与这份应用保持一致；请勿开启旧副本的开关。", comment: ""))
                .font(.caption).foregroundStyle(.secondary)
            if probe.isChecking {
                HStack { ProgressView().controlSize(.small); Text(NSLocalizedString("正在检查这份应用的系统权限…", comment: "")) }
                    .font(.caption)
            } else if let failure = probe.lastFailure {
                Label(failure, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct PermissionSetupGuideCard: View {
    let kind: GuidedSystemPermission
    let granted: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(kind.title, systemImage: kind == .accessibility ? "hand.raised" : "keyboard")
                    .font(.callout.weight(.semibold))
                Spacer()
                Label(NSLocalizedString(granted ? "已开启" : "待开启", comment: ""),
                      systemImage: granted ? "checkmark.circle.fill" : "circle")
                    .font(.caption).foregroundStyle(granted ? Color.green : Color.orange)
            }
            Text(kind.purpose).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Image(nsImage: CurrentPermissionApplication.icon).resizable().frame(width: 52, height: 52)
                    .padding(6)
                    .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                    .accessibilityLabel(Text(NSLocalizedString("拖动当前应用图标添加权限", comment: "")))
                VStack(alignment: .leading, spacing: 5) {
                    Text(NSLocalizedString("打开设置 → 拖入应用 → 开启开关", comment: ""))
                        .font(.callout.weight(.medium))
                    Text(NSLocalizedString("已有这份应用时，直接开启对应开关；没有时，拖入左侧图标或点系统列表的“+”。", comment: ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Button(NSLocalizedString("打开设置并显示引导", comment: "")) {
                    PermissionSetupGuideController.shared.open(kind)
                }.buttonStyle(.borderedProminent)
                Button(NSLocalizedString("在 Finder 中显示", comment: "")) {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }.buttonStyle(.bordered)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
    }
}

@MainActor
final class PermissionSetupGuideController {
    static let shared = PermissionSetupGuideController()
    private var panel: NSPanel?

    func open(_ kind: GuidedSystemPermission) {
        close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 236),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: FloatingPermissionSetupGuide(kind: kind) { [weak self] in self?.close() })
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.midX - 240, y: frame.minY + 32))
        }
        self.panel = panel
        if !NSWorkspace.shared.open(kind.settingsURL) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
        panel.orderFrontRegardless()
    }

    func close() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }
}

private struct FloatingPermissionSetupGuide: View {
    let kind: GuidedSystemPermission
    let close: () -> Void
    @ObservedObject private var probe = SystemPermissionProbe.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(kind.title).font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel(Text(NSLocalizedString("关闭", comment: "")))
            }
            HStack(spacing: 14) {
                Image(nsImage: CurrentPermissionApplication.icon).resizable().frame(width: 64, height: 64)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5])))
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(NSLocalizedString("将图标拖到系统设置的应用列表", comment: "")).font(.callout.weight(.semibold))
                    Text(CurrentPermissionApplication.name + " · " + CurrentPermissionApplication.version).font(.caption)
                    Text(NSLocalizedString("然后开启右侧开关；如果已经存在，核对这份应用后直接开启。", comment: ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Label(NSLocalizedString(kind.granted(in: probe.latest) ? "已开启" : "等待系统确认", comment: ""),
                    systemImage: kind.granted(in: probe.latest) ? "checkmark.circle.fill" : "clock")
                    .foregroundStyle(kind.granted(in: probe.latest) ? Color.green : Color.secondary)
                Spacer()
                Button(NSLocalizedString("重新检查", comment: "")) {
                    Task { await probe.refresh(force: true) }
                }.disabled(probe.isChecking)
                Button(NSLocalizedString("在 Finder 中显示", comment: "")) {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
            }.font(.caption)
            if let failure = probe.lastFailure {
                Text(failure).font(.caption2).foregroundStyle(.orange)
            }
        }
        .padding(18)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            while !Task.isCancelled {
                await probe.refresh()
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
    }
}

#if DEBUG
@MainActor
func renderPermissionGuidePreview(to url: URL) throws {
    let content = VStack(alignment: .leading, spacing: 16) {
        PermissionApplicationIdentityCard()
        PermissionSetupGuideCard(kind: .accessibility, granted: false)
        PermissionSetupGuideCard(kind: .inputMonitoring, granted: false)
    }
    .padding(20)
    .frame(width: 560)
    .background(Color(nsColor: .windowBackgroundColor))
    let renderer = ImageRenderer(content: content)
    renderer.scale = 2
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: url, options: .atomic)
}
#endif
