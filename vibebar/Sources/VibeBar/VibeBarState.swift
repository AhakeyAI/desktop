import Foundation
import SwiftUI

@MainActor
public final class VibeBarState: ObservableObject {
    @Published public var keyboardConnected: Bool = false
    @Published public var batteryLevel: Int? = nil
    @Published public var deviceName: String? = nil

    /// `true` 表示拨杆在 auto 位（switchState == 0），AI 工具调用自动放行
    @Published public var leverIsAuto: Bool = false
    /// 是否已经读取到拨杆状态。读不到时默认 ask（fail-safe）
    @Published public var leverKnown: Bool = false

    @Published public var voiceListening: Bool = false
    @Published public var voiceRecording: Bool = false

    @Published public var agentIcon: NSImage? = nil
    @Published public var agentName: String? = nil
    @Published public var lcdArtworkPath: String? = nil
    @Published public var lcdArtworkRevision: UInt64 = 0
    @Published public var lcdArtworkImage: NSImage? = nil

    public var onOpenMainWindow: (() -> Void)?
    public var onOpenDevice: (() -> Void)?
    public var onOpenLever: (() -> Void)?
    public var onOpenVoice: (() -> Void)?
    public var onOpenAgentWindow: (() -> Void)?

    public init() {}
}
