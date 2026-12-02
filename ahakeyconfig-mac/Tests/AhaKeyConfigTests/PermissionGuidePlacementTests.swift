import XCTest
@testable import AhaKeyConfig

final class PermissionGuidePlacementTests: XCTestCase {
    func testHelperLeavesSidebarAndListAddRemoveControlsClear() {
        let window = CGRect(x: 100, y: 120, width: 700, height: 620)
        let panel = PermissionGuidePlacement.frame(settingsWindow: window,
            panelSize: CGSize(width: 320, height: 82), visibleScreen: CGRect(x: 0, y: 0, width: 1440, height: 900))
        XCTAssertEqual(panel.maxX, window.maxX - 16)
        XCTAssertGreaterThanOrEqual(panel.minY, window.minY + 52)
        let listControls = CGRect(x: window.minX + 220, y: window.minY + 12, width: 90, height: 32)
        XCTAssertFalse(panel.intersects(listControls), "The guide must leave + and − clickable")
        XCTAssertTrue(PermissionGuidePlacement.isInsideApplicationPane(panel, settingsWindow: window))
    }

    func testHelperFollowsSettingsBottomRatherThanScreenBottom() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let window = PermissionGuidePlacement.appKitFrame(
            fromQuartz: CGRect(x: 200, y: 100, width: 900, height: 600), primaryScreenTop: 900)
        let panel = PermissionGuidePlacement.frame(settingsWindow: window,
            panelSize: CGSize(width: 320, height: 82), visibleScreen: screen)
        XCTAssertEqual(panel.minX, window.maxX - 320 - 16)
        XCTAssertEqual(panel.minY, 252)
        let moved = PermissionGuidePlacement.frame(settingsWindow: window.offsetBy(dx: 70, dy: 40),
            panelSize: panel.size, visibleScreen: screen)
        XCTAssertEqual(moved.origin, panel.offsetBy(dx: 70, dy: 40).origin)
    }

    func testSecondaryDisplayAbovePrimaryConvertsAndClampsCorrectly() {
        let screen = CGRect(x: -1280, y: 900, width: 1280, height: 1024)
        let window = PermissionGuidePlacement.appKitFrame(
            fromQuartz: CGRect(x: -1100, y: -800, width: 900, height: 650), primaryScreenTop: 900)
        let panel = PermissionGuidePlacement.frame(settingsWindow: window,
            panelSize: CGSize(width: 320, height: 82), visibleScreen: screen)
        XCTAssertEqual(panel.minY, 1102)
        XCTAssertTrue(screen.contains(panel))
    }

    func testPartlyOffscreenWindowNeverPlacesGuideOffscreen() {
        let screen = CGRect(x: 1440, y: 0, width: 1280, height: 800)
        let panel = PermissionGuidePlacement.frame(settingsWindow: CGRect(x: 2500, y: -200, width: 900, height: 700),
            panelSize: CGSize(width: 320, height: 82), visibleScreen: screen)
        XCTAssertTrue(screen.contains(panel))
        XCTAssertEqual(panel.maxX, screen.maxX - 16)
        XCTAssertEqual(panel.minY, 16)
        XCTAssertFalse(PermissionGuidePlacement.isInsideApplicationPane(panel,
            settingsWindow: CGRect(x: 2500, y: -200, width: 900, height: 700)))
    }
}
