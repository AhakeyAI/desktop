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
}
