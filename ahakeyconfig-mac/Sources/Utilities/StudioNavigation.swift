import AppKit
import AhaKeyConfigShared

enum StudioDestination {
    case device
    case voice
    case lever
}

extension Notification.Name {
    static let ahaKeyStudioOpenDestination = Notification.Name("ahaKeyStudio.openDestination")
}

enum StudioHarnessWindowActivator {
    static func applicationNames(for activity: LatestHookActivity) -> [String] {
        switch activity.host {
        case .orca: return ["Orca"]
        case .lobeHub: return ["LobeHub", "Lobe Hub"]
        case .t3Code: return ["T3 Code", "T3Code"]
        case .codexDesktop: return ["Codex"]
        case .claudeDesktop: return ["Claude"]
        case .terminal: return ["iTerm", "iTerm2", "Terminal"] + clientApplicationNames(for: activity.client)
        case .unidentified:
            return clientApplicationNames(for: activity.client) + ["iTerm", "iTerm2", "Terminal"]
        }
    }

    static func clientApplicationNames(for client: WS3TaskClient) -> [String] {
        switch client {
        case .claude: return ["Claude", "Claude Code"]
        case .cursor: return ["Grok Build", "Cursor"]
        case .codex: return ["Codex"]
        case .kimi: return ["Kimi Code", "Kimi"]
        case .workBuddy: return ["WorkBuddy"]
        case .copilot: return ["GitHub Copilot", "Copilot"]
        case .antigravity: return ["Antigravity", "Antigravity IDE"]
        case .openCode: return ["OpenCode"]
        case .cline: return ["Cline"]
        case .pi: return ["Pi"]
        case .openClaw: return ["OpenClaw"]
        case .deepSeekHarness: return ["DeepSeek Harness"]
        case .orca: return ["Orca"]
        case .t3Code: return ["T3 Code", "T3Code"]
        case .lobeHub: return ["LobeHub", "Lobe Hub"]
        }
    }

    @MainActor
    static func activate(activity: LatestHookActivity) -> Bool {
        let applications = NSWorkspace.shared.runningApplications
        for name in applicationNames(for: activity) {
            guard let application = applications.first(where: {
                $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame ||
                    $0.bundleURL?.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(name) == .orderedSame
            }) else { continue }
            _ = application.unhide()
            guard application.activate(options: [.activateAllWindows, .activateIgnoringOtherApps]) else { return false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                _ = application.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            }
            return true
        }
        return false
    }
}
