import XCTest
@testable import AhaKeyConfig

final class StudioConfigurationModePresentationTests: XCTestCase {
    func testStudioDirectShowsEditingWithoutAnInspectorSession() {
        XCTAssertTrue(StudioConfigurationModePresentation.isEditing(owner: .ahaKeyStudio))
    }

    func testAgentOwnershipShowsKeyboardControl() {
        XCTAssertFalse(StudioConfigurationModePresentation.isEditing(owner: .agentDaemon))
    }
}
