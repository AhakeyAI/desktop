import AppKit
import ApplicationServices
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

@MainActor
private final class PermissionGuideVisibility: ObservableObject {
    @Published var active = false
}

@MainActor
final class PermissionSetupGuideController {
    static let shared = PermissionSetupGuideController()
    private var panel: NSPanel?
    private var positionTimer: Timer?
    private var openedAt = Date.distantPast
    private var settingsWasVisible = false
    private let visibility = PermissionGuideVisibility()

    func open(_ kind: GuidedSystemPermission) {
        close()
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
        // Wait for the actual Settings window instead of placing over our app.
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePlacement() }
        }
        positionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        updatePlacement()
    }

    private func updatePlacement() {
        guard let panel else { return }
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
    }
}

private struct FloatingPermissionSetupGuide: View {
    let kind: GuidedSystemPermission
    @ObservedObject var visibility: PermissionGuideVisibility
    let close: () -> Void
    @ObservedObject private var probe = SystemPermissionProbe.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: CurrentPermissionApplication.icon).resizable().frame(width: 38, height: 38)
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor,
                    style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                .accessibilityLabel(Text(NSLocalizedString("拖动当前应用图标添加权限", comment: "")))
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(String(format: NSLocalizedString("拖入“%@”应用列表", comment: ""), kind.title))
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain).accessibilityLabel(Text(NSLocalizedString("关闭", comment: "")))
                }
                Text(CurrentPermissionApplication.name)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    .help(Bundle.main.bundlePath)
                HStack(spacing: 10) {
                    Label(NSLocalizedString(kind.granted(in: probe.latest) ? "已开启" : "开启对应开关", comment: ""),
                        systemImage: kind.granted(in: probe.latest) ? "checkmark.circle.fill" : "arrow.up")
                        .foregroundStyle(kind.granted(in: probe.latest) ? Color.green : Color.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        Task { await probe.refresh(force: true, afterPendingRead: true) }
                    } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent).controlSize(.mini).disabled(probe.isChecking)
                        .help(NSLocalizedString("重新检查", comment: ""))
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    } label: { Image(systemName: "folder") }
                        .buttonStyle(.plain).help(NSLocalizedString("在 Finder 中显示", comment: ""))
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
