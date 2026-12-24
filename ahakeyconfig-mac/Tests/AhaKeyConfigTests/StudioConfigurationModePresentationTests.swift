import XCTest
@testable import AhaKeyConfig

final class StudioConfigurationModePresentationTests: XCTestCase {
    func testAgentOwnershipShowsKeyboardControl() {
        XCTAssertFalse(StudioConfigurationModePresentation.isEditing(owner: .agentDaemon))
    }
}
