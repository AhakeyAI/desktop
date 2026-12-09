import AppKit
import SwiftUI

/// VibeBar ships no strings of its own. Its labels are looked up in the host app's
/// Localizable.strings (Bundle.main, keyed by the Chinese wording like the rest of AhaKey Studio)
/// and fall back to the English text when the host has no entry (for example VibeBarSmoke).
func vibeBarText(_ key: String, _ fallback: String) -> String {
    NSLocalizedString(key, tableName: nil, bundle: .main, value: fallback, comment: "")
}

struct VibeBarLCDArtworkView: NSViewRepresentable {
    let path: String
    let revision: UInt64

    func makeNSView(context: Context) -> AnimatedGIFLayerView {
        AnimatedGIFLayerView()
    }

    func updateNSView(_ view: AnimatedGIFLayerView, context: Context) {
        _ = revision
        view.configure(path: path, fps: 12, maxPixelSize: 128, plays: true, requiresActiveApp: false)
    }

    static func dismantleNSView(_ nsView: AnimatedGIFLayerView, coordinator: ()) {
        nsView.stopPlayback()
    }
}

struct VibeBarCompactKeyboardItem: View {
    @ObservedObject var state: VibeBarState
    let onFrameChanged: (CGRect, NSScreen) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: state.keyboardConnected ? "keyboard.fill" : "keyboard")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(state.keyboardConnected ? .cyan : .secondary)
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(GeometryReader { geometry in
            VibeBarFrameReporter(contentFrame: geometry.frame(in: .global), report: onFrameChanged)
        })
        .contentShape(Rectangle())
    }

    private var label: String {
        if !state.keyboardConnected { return "—" }
        return state.batteryLevel.map { "\($0)%" } ?? "—"
    }
}

struct VibeBarCompactAgentItem: View {
    @ObservedObject var state: VibeBarState
    let onFrameChanged: (CGRect, NSScreen) -> Void

    var body: some View {
        HStack(spacing: 6) {
            if let icon = state.agentIcon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 14, height: 14)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            } else {
                Image(systemName: "macwindow")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.indigo)
            }
            Text(state.agentName ?? vibeBarText("会话", "Session"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(GeometryReader { geometry in
            VibeBarFrameReporter(contentFrame: geometry.frame(in: .global), report: onFrameChanged)
        })
        .contentShape(Rectangle())
    }
}

struct VibeBarLeverIcon: View {
    let isAuto: Bool?

    var body: some View {
        Group {
            if let isAuto {
                Canvas { context, size in
                    let unit = min(size.width, size.height)
                    let tint = isAuto ? Color.green : Color.orange
                    let base = CGRect(x: unit * 0.24, y: unit * 0.46,
                        width: unit * 0.52, height: unit * 0.42)
                    let basePath = Path(roundedRect: base, cornerRadius: unit * 0.09)
                    context.fill(basePath, with: .color(.gray.opacity(0.35)))
                    context.stroke(basePath, with: .color(.gray.opacity(0.7)), lineWidth: unit * 0.05)

                    let pivot = CGPoint(x: unit * 0.5, y: unit * 0.55)
                    let tip = isAuto
                        ? CGPoint(x: unit * 0.2, y: unit * 0.16)
                        : CGPoint(x: unit * 0.8, y: unit * 0.84)
                    var shaft = Path()
                    shaft.move(to: pivot)
                    shaft.addLine(to: tip)
                    context.stroke(shaft, with: .color(.white.opacity(0.9)),
                        style: StrokeStyle(lineWidth: unit * 0.18, lineCap: .round))
                    context.stroke(shaft, with: .color(tint),
                        style: StrokeStyle(lineWidth: unit * 0.08, lineCap: .round))
                    context.fill(Path(ellipseIn: CGRect(x: unit * 0.42, y: unit * 0.47,
                        width: unit * 0.16, height: unit * 0.16)), with: .color(.gray))
                }
                .frame(width: 20, height: 20)
            } else {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel(isAuto == nil ? vibeBarText("未知", "Unknown") :
            vibeBarText(isAuto! ? "自动" : "手动", isAuto! ? "Auto" : "Ask"))
    }
}

struct VibeBarExpandedMenu: View {
    @ObservedObject var state: VibeBarState
    let onAppear: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onFrameChanged: (CGRect, NSScreen) -> Void
    let onCompact: () -> Void
    let onOpenDevice: () -> Void
    let onOpenLever: () -> Void
    let onOpenVoice: () -> Void
    let onOpenAgent: () -> Void
    let onExitIsland: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Group {
                    if let image = state.lcdArtworkImage {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                    } else if let path = state.lcdArtworkPath {
                        VibeBarLCDArtworkView(path: path, revision: state.lcdArtworkRevision)
                            .id("\(path)#\(state.lcdArtworkRevision)")
                    } else {
                        Image(systemName: state.keyboardConnected ? "keyboard.fill" : "keyboard")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(state.keyboardConnected ? .cyan : .secondary)
                    }
                }
                .frame(width: 56, height: 36)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 6))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.14), lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text("AhaKey Island")
                        .font(.system(size: 16, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onCompact) {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                statusTile(
                    title: vibeBarText("设备", "Device"),
                    systemName: state.keyboardConnected ? "keyboard.fill" : "keyboard",
                    value: state.keyboardConnected ? state.batteryLevel.map { "\($0)%" } ?? "—" : vibeBarText("未连接", "Off"),
                    tint: state.keyboardConnected ? .cyan : .secondary,
                    action: onOpenDevice
                )
                statusTile(
                    title: vibeBarText("拨杆", "Lever"),
                    systemName: "",
                    value: leverValue,
                    tint: leverTint,
                    customIcon: AnyView(VibeBarLeverIcon(isAuto: state.leverKnown ? state.leverIsAuto : nil)),
                    action: onOpenLever
                )
                statusTile(
                    title: vibeBarText("语音", "Voice"),
                    systemName: voiceIcon,
                    value: voiceValue,
                    tint: voiceTint,
                    action: onOpenVoice
                )
                statusTile(
                    title: vibeBarText("会话", "Session"),
                    systemName: "macwindow",
                    value: state.agentName ?? vibeBarText("打开", "Open"),
                    tint: .indigo,
                    image: state.agentIcon,
                    action: onOpenAgent
                )
            }

            HStack(spacing: 8) {
                Button(action: onExitIsland) {
                    HStack(spacing: 6) {
                        Image(systemName: "power")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.12), in: Circle())
                        Text(vibeBarText("关闭灵动岛", "Exit island"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(vibeBarText("关闭灵动岛", "Exit island"))
                Spacer()
                Text(vibeBarText("移开光标即可收起", "Move cursor away to collapse"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 420)
        .foregroundStyle(.white)
        .background(GeometryReader { geometry in
            VibeBarFrameReporter(contentFrame: geometry.frame(in: .global), report: onFrameChanged)
        })
        .contentShape(Rectangle())
        .onAppear(perform: onAppear)
        .onHover(perform: onHoverChanged)
    }

    private var subtitle: String {
        if let name = state.deviceName, state.keyboardConnected {
            return name
        }
        return state.keyboardConnected ? vibeBarText("已连接", "Connected") : vibeBarText("未连接", "Disconnected")
    }

    private var leverValue: String {
        guard state.leverKnown else { return vibeBarText("未知", "Unknown") }
        return state.leverIsAuto ? vibeBarText("自动", "Auto") : vibeBarText("手动", "Ask")
    }

    private var leverTint: Color {
        guard state.leverKnown else { return .secondary }
        return state.leverIsAuto ? .green : .orange
    }

    private var voiceIcon: String {
        if state.voiceRecording { return "mic.fill" }
        if state.voiceListening { return "waveform" }
        return "mic.slash"
    }

    private var voiceValue: String {
        if state.voiceRecording { return vibeBarText("录音中", "Rec") }
        if state.voiceListening { return vibeBarText("已开启", "On") }
        return vibeBarText("Off", "Off")
    }

    private var voiceTint: Color {
        if state.voiceRecording { return .red }
        if state.voiceListening { return .green }
        return .secondary
    }

    private func statusTile(
        title: String,
        systemName: String,
        value: String,
        tint: Color,
        image: NSImage? = nil,
        customIcon: AnyView? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        Button {
            action?()
        } label: {
            VStack(spacing: 4) {
                if let customIcon {
                    customIcon
                } else if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Text(value)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 90, height: 64)
        }
        .buttonStyle(.borderless)
        .disabled(action == nil)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
