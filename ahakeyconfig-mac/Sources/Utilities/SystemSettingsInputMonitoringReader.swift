import ApplicationServices
import AppKit
import Foundation

enum SystemSettingsPermissionKind {
    case inputMonitoring
    case accessibility

    var windowTitles: Set<String> {
        switch self {
        case .inputMonitoring: ["输入监控", "Input Monitoring"]
        case .accessibility: ["辅助功能", "Accessibility"]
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
                      let checkbox = firstCheckbox(in: parent),
                      let value = number(checkbox, kAXValueAttribute)?.boolValue else { return }
                states.append(value)
            }
        }
        guard !states.isEmpty else { return nil }
        return states.allSatisfy { $0 }
    }

    private static func walk(_ element: AXUIElement, visit: (AXUIElement) -> Void) {
        visit(element)
        for child in children(of: element) { walk(child, visit: visit) }
    }

    private static func firstCheckbox(in element: AXUIElement) -> AXUIElement? {
        if string(element, kAXRoleAttribute) == "AXCheckBox" { return element }
        for child in children(of: element) {
            if let checkbox = firstCheckbox(in: child) { return checkbox }
        }
        return nil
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
