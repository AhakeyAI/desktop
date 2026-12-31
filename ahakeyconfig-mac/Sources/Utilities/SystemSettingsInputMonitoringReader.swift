import ApplicationServices
import AppKit
import Foundation

enum SystemSettingsPermissionKind {
    case inputMonitoring
    case accessibility

    var windowTitles: Set<String> {
        switch self {
        case .inputMonitoring: ["输入监控", "Input Monitoring", "입력 모니터링"]
        case .accessibility: ["辅助功能", "Accessibility", "손쉬운 사용", "系统与 App 保护覆盖",
                              "系统和 App 保护覆盖", "System & App Protection Override", "System & App Protection Overrides"]
        }
    }
}

enum SystemSettingsInputMonitoringReader {
    static func readCurrentApplicationState(
        appName: String,
        kind: SystemSettingsPermissionKind = .inputMonitoring
    ) -> Bool? {
        guard AXIsProcessTrusted() else { return nil }
        guard let settings = NSRunningApplication.runningApplications(
            withBundleIdentifier: "com.apple.systempreferences").first else { return nil }
        let application = AXUIElementCreateApplication(settings.processIdentifier)
        var rawWindows: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &rawWindows) == .success,
              let windows = rawWindows as? [AXUIElement] else { return nil }

        var states: [Bool] = []
        for window in windows {
            var windowTexts: [String] = []
            walk(window) { element in
                guard string(element, kAXRoleAttribute) == "AXStaticText" else { return }
                windowTexts.append(string(element, kAXValueAttribute))
            }
            guard !Set(windowTexts).isDisjoint(with: kind.windowTitles) else { continue }
            walk(window) { element in
                guard string(element, kAXRoleAttribute) == "AXStaticText",
                      string(element, kAXValueAttribute) == appName,
                      let parent = parent(of: element),
                      let checkbox = uniqueToggle(in: parent),
                      let value = number(checkbox, kAXValueAttribute)?.boolValue else { return }
                states.append(value)
            }
        }
        return states.count == 1 ? states.first : nil
    }

    private static func walk(_ element: AXUIElement, visit: (AXUIElement) -> Void) {
        visit(element)
        for child in children(of: element) { walk(child, visit: visit) }
    }

    private static func uniqueToggle(in element: AXUIElement) -> AXUIElement? {
        var toggles: [AXUIElement] = []
        walk(element) { child in
            let role = string(child, kAXRoleAttribute)
            if role == "AXCheckBox" || role == "AXSwitch" { toggles.append(child) }
        }
        return toggles.count == 1 ? toggles.first : nil
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &raw) == .success,
              let children = raw as? [AXUIElement] else { return [] }
        return children
    }

    private static func parent(of element: AXUIElement) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &raw) == .success,
              let raw else { return nil }
        return raw as! AXUIElement
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let value = raw as? String else { return "" }
        return value
    }

    private static func number(_ element: AXUIElement, _ attribute: String) -> NSNumber? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else { return nil }
        return raw as? NSNumber
    }
}
