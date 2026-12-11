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

enum VibeBarCompactLeadingStatus: Equatable {
    case voiceInput
    case agentArtwork
    case battery

    init(voiceRecording: Bool, agentIsWorking: Bool, agentIsCompleted: Bool = false) {
        if voiceRecording {
            self = .voiceInput
        } else if agentIsWorking || agentIsCompleted {
            self = .agentArtwork
        } else {
            self = .battery
        }
    }
}

struct VibeBarCompactKeyboardItem: View {
    @ObservedObject var state: VibeBarState
    let onFrameChanged: (CGRect, NSScreen) -> Void

    var body: some View {
        HStack(spacing: 6) {
            switch VibeBarCompactLeadingStatus(
                voiceRecording: state.voiceRecording,
                agentIsWorking: state.agentIsWorking,
                agentIsCompleted: state.agentIsCompleted
            ) {
            case .voiceInput:
                Group {
                    if let path = Bundle.main.url(forResource: "voice-waveform-white", withExtension: "gif",
                                                  subdirectory: "StatusHookIcons")?.path {
                        VibeBarLCDArtworkView(path: path, revision: 0)
                    } else {
                        Image(systemName: "waveform")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 20, height: 20)
                .accessibilityLabel(vibeBarText("录音中", "Recording"))
            case .agentArtwork:
                if let path = state.agentArtworkPath {
                    VibeBarLCDArtworkView(path: path, revision: 0)
                        .frame(width: 20, height: 20)
                        .accessibilityLabel(vibeBarText(state.agentIsCompleted ? "已完成" : "工作中",
                                                        state.agentIsCompleted ? "Done" : "Working"))
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.indigo)
                        .frame(width: 20, height: 20)
                }
                VibeBarHookLightsView(state: state)
            case .battery:
                Image(systemName: state.keyboardConnected ? "keyboard.fill" : "keyboard")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(state.keyboardConnected ? .cyan : .secondary)
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 0)
        .padding(.vertical, 3)
        .background(GeometryReader { geometry in
            VibeBarFrameReporter(contentFrame: geometry.frame(in: .global), report: onFrameChanged)
        })
        .contentShape(Rectangle())
    }

    private var label: String {
        guard let battery = state.batteryLevel else { return "—" }
        return state.telemetryIsStale ? "\(battery)%·\(vibeBarText("上次", "Last"))" : "\(battery)%"
    }
}

struct VibeBarHookLightsView: View {
    @ObservedObject var state: VibeBarState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.125, paused: !isAnimated)) { timeline in
            Canvas { context, _ in
                let colors = colors(at: timeline.date.timeIntervalSince1970)
                for index in colors.indices {
                    let rect = CGRect(x: CGFloat(index * 6), y: 1, width: 4, height: 4)
                    context.fill(Path(ellipseIn: rect), with: .color(colors[index]))
                }
            }
        }
        .frame(width: 46, height: 6)
        .accessibilityLabel("Hook")
    }

    private var isAnimated: Bool {
        VibeBarHookLightPalette.isAnimated(state: state, reduceMotion: reduceMotion)
    }

    private func colors(at time: TimeInterval) -> [Color] {
        VibeBarHookLightPalette.colors(state: state, at: time)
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
            if state.agentIsWorking {
                Text(vibeBarText("工作中", "Working"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            } else if state.agentIsCompleted {
                Text(vibeBarText("已完成", "Done"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, 0)
        .padding(.vertical, 3)
        .background(GeometryReader { geometry in
            VibeBarFrameReporter(contentFrame: geometry.frame(in: .global), report: onFrameChanged)
        })
        .contentShape(Rectangle())
    }
}

struct VibeBarLeverIcon: View {
    let isAuto: Bool?
    var isStale: Bool = false

    var body: some View {
        Group {
            if let isAuto {
                Canvas { context, size in
                    let unit = min(size.width, size.height)
                    let tint = Color.white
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
            vibeBarText(isStale ? "上次" : "当前", isStale ? "Last" : "Current") + " " +
            vibeBarText(isAuto! ? "自动" : "手动", isAuto! ? "Auto" : "Ask"))
    }
}

struct VibeBarExpandedMenu: View {
    @ObservedObject var state: VibeBarState
    let onAppear: () -> Void
    let onHoverChanged: (Bool) -> Void
    let onFrameChanged: (CGRect, NSScreen) -> Void
    let onOpenDevice: () -> Void
    let onOpenLever: () -> Void
    let onOpenVoice: () -> Void
    let onOpenAgent: () -> Void
    let onExitIsland: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AhaKey Island")
                    .font(.system(size: 16, weight: .semibold))
                Text(String(format: vibeBarText("当前模式：%@", "Mode: %@"),
                            state.keyboardModeName ?? vibeBarText("未知", "Unknown")))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                statusTile(
                    systemName: state.keyboardConnected ? "keyboard.fill" : "keyboard",
                    value: batteryValue,
                    tint: .white,
                    action: onOpenDevice
                )
                statusTile(
                    systemName: "",
                    value: leverValue,
                    tint: .white,
                    customIcon: AnyView(VibeBarLeverIcon(isAuto: state.leverKnown ? state.leverIsAuto : nil,
                        isStale: state.telemetryIsStale)),
                    action: onOpenLever
                )
                statusTile(
                    systemName: voiceIcon,
                    value: voiceValue,
                    tint: voiceTint,
                    action: onOpenVoice
                )
                statusTile(
                    systemName: "macwindow",
                    value: agentValue,
                    tint: .indigo,
                    image: state.agentIcon,
                    action: onOpenAgent
                )
            }

            HStack(spacing: 8) {
                Spacer()
                Button(action: onExitIsland) {
                    Image(systemName: "power")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .help(vibeBarText("关闭灵动岛", "Exit island"))
                .accessibilityLabel(vibeBarText("关闭灵动岛", "Exit island"))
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

    private var batteryValue: String {
        let prefix = vibeBarText("设备", "Device")
        if let battery = state.batteryLevel {
            let value = state.telemetryIsStale ? "\(battery)%·\(vibeBarText("上次", "Last"))" : "\(battery)%"
            return prefix + value
        }
        return prefix + (state.keyboardConnected ? "—" : vibeBarText("未连接", "Off"))
    }

    private var leverValue: String {
        let prefix = vibeBarText("拨杆", "Switch")
        guard state.leverKnown else { return prefix + vibeBarText("未知", "Unknown") }
        let value = state.leverIsAuto ? vibeBarText("自动", "Auto") : vibeBarText("手动", "Ask")
        return prefix + (state.telemetryIsStale ? "\(value)·\(vibeBarText("上次", "Last"))" : value)
    }

    private var voiceIcon: String {
        if state.voiceRecording { return "mic.fill" }
        if state.voiceListening { return "waveform" }
        return "mic.slash"
    }

    private var voiceValue: String {
        let prefix = vibeBarText("语音", "Voice")
        if state.voiceRecording { return prefix + vibeBarText("录音中", "Recording") }
        if state.voiceListening { return prefix + vibeBarText("开启", "On") }
        return prefix + vibeBarText("Off", "Off")
    }

    private var voiceTint: Color {
        if state.voiceRecording { return .red }
        if state.voiceListening { return .white }
        return .secondary
    }

    private var agentValue: String {
        guard state.agentIsWorking else { return vibeBarText("打开", "Open") }
        let working = vibeBarText("工作中", "Working")
        return state.agentName.map { "\($0)\(working)" } ?? working
    }

    private func statusTile(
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
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: systemName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 20, height: 20)
                }
                Text(value)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
            .frame(width: 96, height: 48)
        }
        .buttonStyle(.borderless)
        .disabled(action == nil)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
