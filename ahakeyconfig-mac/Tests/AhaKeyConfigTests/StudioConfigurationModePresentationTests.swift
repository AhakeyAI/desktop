import XCTest
@testable import AhaKeyConfig

final class StudioConfigurationModePresentationTests: XCTestCase {
    func testStudioDirectShowsEditingWithoutAnInspectorSession() {
        XCTAssertTrue(StudioConfigurationModePresentation.isEditing(owner: .ahaKeyStudio))
    }

    func testAgentOwnershipShowsKeyboardControl() {
        XCTAssertFalse(StudioConfigurationModePresentation.isEditing(owner: .agentDaemon))
    }

    func testLocalEditingStatusTracksModifyAndBackWithoutWaitingForBluetooth() {
        XCTAssertTrue(StudioConfigurationModePresentation.isEditing(owner: .agentDaemon, editingDraft: true))
        XCTAssertFalse(StudioConfigurationModePresentation.isEditing(owner: .agentDaemon, editingDraft: false))
    }
}
