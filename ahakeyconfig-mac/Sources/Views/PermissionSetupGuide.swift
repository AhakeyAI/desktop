import AppKit
import ApplicationServices
import SwiftUI

enum GuidedSystemPermission: String, CaseIterable, Identifiable {
    case bluetooth, accessibility, inputMonitoring, dictation
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bluetooth: return NSLocalizedString("蓝牙", comment: "")
        case .accessibility: return NSLocalizedString("辅助功能", comment: "")
        case .inputMonitoring: return NSLocalizedString("输入监控", comment: "")
        case .dictation: return NSLocalizedString("听写", comment: "")
        }
    }
    static var accessibilityHint: String {
        if #available(macOS 27, *) {
            return NSLocalizedString("在“系统与 App 保护覆盖”中查看 AhaKey Studio 的控制范围。仅允许部分 App 时，全局语音键可能无法使用。", comment: "")
        }
        return NSLocalizedString("请在系统设置的“辅助功能”中允许 AhaKey Studio。", comment: "")
    }
    var settingsURL: URL {
        switch self {
        case .bluetooth:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!
        case .accessibility:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        case .inputMonitoring:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        case .dictation:
            return URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
        }
    }
    func granted(in snapshot: SystemPermissionSnapshot?) -> Bool {
        switch self {
        case .bluetooth: return snapshot?.bluetooth == .authorized
        case .accessibility: return snapshot?.accessibility == true && snapshot?.postEvents == true
        case .inputMonitoring: return snapshot?.inputMonitoring == true
        case .dictation: return false
        }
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

@MainActor
private final class PermissionGuideVisibility: ObservableObject {
    @Published var active = false
}

@MainActor
final class PermissionSetupGuideController {
    static let shared = PermissionSetupGuideController()
    private var panel: NSPanel?
    private var activeKind: GuidedSystemPermission?
    private var positionTimer: Timer?
    private var openedAt = Date.distantPast
    private var settingsWasVisible = false
    private let visibility = PermissionGuideVisibility()

    func open(_ kind: GuidedSystemPermission) {
        close()
        activeKind = kind
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 82),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: FloatingPermissionSetupGuide(kind: kind, visibility: visibility) { [weak self] in self?.close() })
        self.panel = panel
        openedAt = Date()
        settingsWasVisible = false
        if !NSWorkspace.shared.open(kind.settingsURL) {
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
        }
        activateSystemSettings()
        if kind == .dictation { scrollSettingsToDictation() }
        // Wait for the actual Settings window instead of placing over our app.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePlacement() }
        }
        positionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        updatePlacement()
    }

    func activateSystemSettings() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
            settings?.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
    }

    private func scrollSettingsToDictation() {
        for delay in [0.6, 1.2, 1.8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, activeKind == .dictation, AXIsProcessTrusted(),
                      let settings = NSRunningApplication.runningApplications(
                          withBundleIdentifier: "com.apple.systempreferences").first else { return }
                let application = AXUIElementCreateApplication(settings.processIdentifier)
                var rawWindows: CFTypeRef?
                guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &rawWindows) == .success,
                      let windows = rawWindows as? [AXUIElement] else { return }
                var scrollBars: [(AXUIElement, CGFloat)] = []
                func walk(_ element: AXUIElement) {
                    var role: CFTypeRef?
                    AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                    if (role as? String) == "AXScrollBar" {
                        var position: CFTypeRef?
                        if AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
                           let position {
                            var point = CGPoint.zero
                            if AXValueGetValue(position as! AXValue, .cgPoint, &point) {
                                scrollBars.append((element, point.x))
                            }
                        }
                    }
                    var children: CFTypeRef?
                    if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success,
                       let children = children as? [AXUIElement] {
                        children.forEach(walk)
                    }
                }
                windows.forEach(walk)
                if let contentScrollBar = scrollBars.max(by: { $0.1 < $1.1 })?.0 {
                    AXUIElementSetAttributeValue(contentScrollBar, kAXValueAttribute as CFString, 1.0 as CFNumber)
                }
            }
        }
    }

    private func updatePlacement() {
        guard let panel else { return }
        if PermissionFlowCoordinator.shared.isRequestInFlight { return }
        let settingsApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences")
        guard let settings = settingsApps.first(where: { $0.isActive }) ?? settingsApps.first else {
            if visibility.active { visibility.active = false }
            if panel.isVisible { panel.orderOut(nil) }
            if settingsWasVisible || Date().timeIntervalSince(openedAt) > 5 { close() }
            return
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == settings.processIdentifier,
              !settings.isHidden else {
            if visibility.active { visibility.active = false }
            if panel.isVisible { panel.orderOut(nil) }
            if settingsWasVisible,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                close()
            }
            return
        }
        guard let window = settingsWindowFrame(pid: settings.processIdentifier),
              let screen = NSScreen.screens.max(by: {
                  let left = $0.frame.intersection(window), right = $1.frame.intersection(window)
                  return (left.isNull ? 0 : left.width * left.height) < (right.isNull ? 0 : right.width * right.height)
              }) else {
            if visibility.active { visibility.active = false }
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        let frame = PermissionGuidePlacement.frame(settingsWindow: window,
            panelSize: CGSize(width: 320, height: 82), visibleScreen: screen.visibleFrame)
        guard PermissionGuidePlacement.isInsideApplicationPane(frame, settingsWindow: window) else {
            if visibility.active { visibility.active = false }
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        settingsWasVisible = true
        if !visibility.active { visibility.active = true }
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private func settingsWindowFrame(pid: pid_t) -> CGRect? {
        // Window metadata provides geometry only; never request screen capture.
        if let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            let frames = rows.compactMap { row -> CGRect? in
                guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                      (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                      let dictionary = row[kCGWindowBounds as String] as? [String: Any],
                      let frame = CGRect(dictionaryRepresentation: dictionary as CFDictionary),
                      frame.width > 350, frame.height > 250 else { return nil }
                return PermissionGuidePlacement.appKitFrame(fromQuartz: frame,
                    primaryScreenTop: NSScreen.screens.first?.frame.maxY ?? 0)
            }
            if let frame = frames.max(by: { $0.width * $0.height < $1.width * $1.height }) { return frame }
        }
        // Use AX only if already authorized, without displaying a permission prompt.
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let windows = rawWindows as? [AXUIElement] else { return nil }
        return windows.compactMap { window -> CGRect? in
            var position: CFTypeRef?, size: CFTypeRef?, minimized: CFTypeRef?
            AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimized)
            guard (minimized as? NSNumber)?.boolValue != true,
                  AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &position) == .success,
                  AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &size) == .success,
                  let position, let size,
                  CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero, dimensions = CGSize.zero
            guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
                  AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
                  dimensions.width > 350, dimensions.height > 250 else { return nil }
            return PermissionGuidePlacement.appKitFrame(fromQuartz: CGRect(origin: point, size: dimensions),
                primaryScreenTop: NSScreen.screens.first?.frame.maxY ?? 0)
        }.max(by: { $0.width * $0.height < $1.width * $1.height })
    }

    func close() {
        if visibility.active { visibility.active = false }
        positionTimer?.invalidate()
        positionTimer = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        activeKind = nil
    }
}

private struct FloatingPermissionSetupGuide: View {
    let kind: GuidedSystemPermission
    @ObservedObject var visibility: PermissionGuideVisibility
    let close: () -> Void
    @ObservedObject private var probe = SystemPermissionProbe.shared
    @ObservedObject private var voiceRelay = VoiceRelayService.shared
    @ObservedObject private var nativeSpeech = NativeSpeechTranscriptionService.shared

    private var isGranted: Bool {
        if kind == .dictation { return nativeSpeech.dictationEnabled }
        return kind == .inputMonitoring ? voiceRelay.inputMonitoringGranted : kind.granted(in: probe.latest)
    }
    private var instruction: String {
        if kind == .dictation { return NSLocalizedString("在“听写”中开启开关", comment: "") }
        if #available(macOS 27, *), kind == .accessibility {
            return NSLocalizedString("检查“系统与 App 保护覆盖”", comment: "")
        }
        if isGranted { return kind.title }
        return String(format: NSLocalizedString("拖入“%@”应用列表", comment: ""), kind.title)
    }
    private var statusText: String {
        if kind == .inputMonitoring { return voiceRelay.monitoringState.label }
        if #available(macOS 27, *), kind == .accessibility, !isGranted {
            return NSLocalizedString("检查可控制的 App", comment: "")
        }
        if kind == .bluetooth && isGranted { return NSLocalizedString("系统已开启，重启后生效", comment: "") }
        return NSLocalizedString(isGranted ? "已开启" : "开启对应开关", comment: "")
    }

    var body: some View {
        HStack(spacing: 10) {
            if kind == .dictation {
                Image(systemName: "mic").font(.system(size: 28, weight: .medium)).foregroundStyle(.blue)
                    .frame(width: 48, height: 48)
            } else {
                Image(nsImage: CurrentPermissionApplication.icon).resizable().frame(width: 38, height: 38)
                    .padding(5)
                    .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor,
                        style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                    .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                    .accessibilityLabel(Text(NSLocalizedString("拖动当前应用图标添加权限", comment: "")))
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(instruction)
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel(Text(NSLocalizedString("关闭", comment: "")))
                }
                Text(CurrentPermissionApplication.name)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    .help(Bundle.main.bundlePath)
                HStack(spacing: 10) {
                    Label(statusText, systemImage: isGranted ? "checkmark.circle.fill" : "arrow.up")
                        .foregroundStyle(isGranted ? Color.green : Color.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        Task {
                            await probe.refresh(force: true, afterPendingRead: true)
                            voiceRelay.refreshPermissions()
                            nativeSpeech.refreshPermissions()
                        }
                    } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent).controlSize(.mini).disabled(probe.isChecking)
                        .help(NSLocalizedString("重新检查", comment: ""))
                    if kind != .dictation {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        } label: { Image(systemName: "folder") }
                            .buttonStyle(.plain).help(NSLocalizedString("在 Finder 中显示", comment: ""))
                    }
                }.font(.caption2)
            }
        }
        .padding(10)
        .frame(width: 320, height: 82)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.2)))
        .task(id: visibility.active) {
            guard visibility.active else { return }
            while !Task.isCancelled {
                await probe.refresh()
                voiceRelay.refreshPermissions(onlyIfChanged: true)
                nativeSpeech.refreshPermissions(onlyIfChanged: true)
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
    }
}

#if DEBUG
@MainActor
func renderPermissionGuidePreview(to url: URL) throws {
    let renderer = ImageRenderer(content: FloatingPermissionSetupGuide(kind: .accessibility,
        visibility: PermissionGuideVisibility(), close: {}))
    renderer.scale = 2
    guard let image = renderer.cgImage,
          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: url, options: .atomic)
}
#endif
