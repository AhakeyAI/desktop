import CoreGraphics

enum PermissionGuidePlacement {
    static func appKitFrame(fromQuartz frame: CGRect, primaryScreenTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenTop - frame.maxY, width: frame.width, height: frame.height)
    }

    /// If Settings is clipped or too narrow, hide the guide rather than moving
    /// it over navigation or the application's + / − controls.
    static func isInsideApplicationPane(_ panel: CGRect, settingsWindow: CGRect) -> Bool {
        let sidebar = min(260, settingsWindow.width * 0.34)
        return settingsWindow.contains(panel) &&
            panel.minX >= settingsWindow.minX + sidebar + 72 &&
            panel.minY >= settingsWindow.minY + 52
    }

    static func frame(settingsWindow: CGRect, panelSize: CGSize, visibleScreen: CGRect) -> CGRect {
        let margin: CGFloat = 16
        let width = min(panelSize.width, max(1, visibleScreen.width - 2 * margin))
        let height = min(panelSize.height, max(1, visibleScreen.height - 2 * margin))
        let x = min(max(settingsWindow.maxX - width - margin, visibleScreen.minX + margin),
                    visibleScreen.maxX - width - margin)
        let y = min(max(settingsWindow.minY + 52, visibleScreen.minY + margin),
                    visibleScreen.maxY - height - margin)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
