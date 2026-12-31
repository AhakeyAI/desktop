import CoreGraphics
import Foundation

enum InputMonitoringPermissionPolicy {
    enum State: Equatable {
        case denied, needsRestart, available, enabled

        var usable: Bool { self == .enabled || self == .available }

        var label: String {
            switch self {
            case .enabled: return NSLocalizedString("已开启", comment: "")
            case .available: return NSLocalizedString("可监听", comment: "")
            case .needsRestart: return NSLocalizedString("待重启生效", comment: "")
            case .denied: return NSLocalizedString("待开启", comment: "")
            }
        }
    }

    static func state(listenEventAccess: Bool, accessibility: Bool, visibleSwitch: Bool?,
                      canListen: () -> Bool) -> State {
        if visibleSwitch == false { return .denied }
        guard listenEventAccess else { return visibleSwitch == true ? .needsRestart : .denied }
        if visibleSwitch == true || !accessibility { return .enabled }
        // Accessibility can also grant event listening. Report capability separately
        // when System Settings cannot establish the dedicated switch's value.
        return canListen() ? .available : .denied
    }

    static func canCreateListener() -> Bool {
        // No run-loop source is installed. This checks creation without observing keystrokes.
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
            options: .listenOnly, eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: { _, _, event, _ in Unmanaged.passUnretained(event) }, userInfo: nil) else {
            return false
        }
        defer { CFMachPortInvalidate(tap) }
        return CGEvent.tapIsEnabled(tap: tap)
    }
}

enum VoicePermissionReadiness: Equatable {
    case needsRestart, needsSpeech, needsKeyboardAccess, waitingForListener, manualOnly, ready

    static func isControlLimited(accessibility: Bool, postEvents: Bool) -> Bool {
        // Neither API enumerates the apps the user selected. A mismatch only
        // establishes that not all capabilities required by the relay are available.
        accessibility != postEvents
    }

    static func resolve(restart: Bool, speechReady: Bool, keyboardAccess: Bool, listening: Bool, hasRoute: Bool) -> Self {
        if restart { return .needsRestart }
        if !speechReady { return .needsSpeech }
        if !keyboardAccess { return .needsKeyboardAccess }
        if !listening { return .waitingForListener }
        return hasRoute ? .ready : .manualOnly
    }

    var label: String {
        switch self {
        case .needsRestart: return NSLocalizedString("待重启生效", comment: "")
        case .needsSpeech: return NSLocalizedString("等待语音权限", comment: "")
        case .needsKeyboardAccess: return NSLocalizedString("等待语音键授权", comment: "")
        case .waitingForListener: return NSLocalizedString("语音键监听未启动", comment: "")
        case .manualOnly: return NSLocalizedString("可手动测试", comment: "")
        case .ready: return NSLocalizedString("等待触发", comment: "")
        }
    }
}
