import XCTest
@testable import AhaKeyConfig

final class StudioModeSelectionTests: XCTestCase {
    func testLightingEditorKeepsChosenModeAcrossHandoffAndReconnect() {
        // Captured HIL pattern: browsing Kimi, App gives BLE back to Agent,
        // live mode disappears then reports the unchanged physical Codex mode.
        var selected = AhaKeyModeSlot.mode3
        for report: Int? in [nil, 2] {
            selected = StudioModeSelection.followingDevice(current: selected, reportedMode: report,
                                                           isEditing: true, hasFixedKeyTarget: false)
        }
        XCTAssertEqual(selected, .mode3)
    }
}
