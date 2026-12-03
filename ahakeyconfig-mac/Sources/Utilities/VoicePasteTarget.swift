import AppKit
import ApplicationServices

/// A confirmed input in the foreground app. Keep the element so that a
/// delayed transcript cannot be pasted into a different field or app.
@MainActor
struct VoicePasteTarget {
    private let pid: pid_t
    private let element: AXUIElement

    static func current() -> Self? {
        guard AXIsProcessTrusted(), let frontmost = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = frontmost.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let value = attribute(kAXFocusedUIElementAttribute, of: app),
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let focused = unsafeBitCast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(focused, 0.15)
        guard attribute(kAXEnabledAttribute, of: focused) as? Bool != false,
              attribute(kAXSubroleAttribute, of: focused) as? String != kAXSecureTextFieldSubrole,
              let role = attribute(kAXRoleAttribute, of: focused) as? String else { return nil }

        // Terminal emulators accept paste into a focused terminal buffer even
        // when their accessibility text has no writable value.
        let terminals = ["com.apple.Terminal", "com.googlecode.iterm2"]
        if role == kAXTextAreaRole, let identifier = frontmost.bundleIdentifier, terminals.contains(identifier) {
            return Self(pid: pid, element: focused)
        }
        if let editable = attribute("AXEditable", of: focused) as? Bool {
            return editable ? Self(pid: pid, element: focused) : nil
        }
        guard [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              isSettable(kAXValueAttribute, of: focused) || isSettable(kAXSelectedTextAttribute, of: focused) else { return nil }
        return Self(pid: pid, element: focused)
    }

    func isStillFocused() -> Bool {
        guard let current = Self.current() else { return false }
        return current.pid == pid && CFEqual(current.element, element)
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func isSettable(_ name: String, of element: AXUIElement) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }
}
