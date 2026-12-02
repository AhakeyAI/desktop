import CoreGraphics

enum PermissionGuidePlacement {
    static func appKitFrame(fromQuartz frame: CGRect, primaryScreenTop: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenTop - frame.maxY, width: frame.width, height: frame.height)
    }

    static func frame(settingsWindow: CGRect, panelSize: CGSize, visibleScreen: CGRect) -> CGRect {
        let margin: CGFloat = 12
        let width = min(panelSize.width, max(1, visibleScreen.width - 2 * margin))
        let height = min(panelSize.height, max(1, visibleScreen.height - 2 * margin))
        let x = min(max(settingsWindow.midX - width / 2, visibleScreen.minX + margin),
                    visibleScreen.maxX - width - margin)
        let y = min(max(settingsWindow.minY + margin, visibleScreen.minY + margin),
                    visibleScreen.maxY - height - margin)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
