import XCTest
import AVFoundation
@testable import AhaKeyConfig

final class MicrophonePermissionPolicyTests: XCTestCase {
    func testNotDeterminedRequestsSystemPromptInsteadOfOpeningSettings() {
        XCTAssertEqual(MicrophonePermissionPolicy.action(for: .notDetermined), .request)
        XCTAssertFalse(MicrophonePermissionPolicy.shouldOpenSettingsAfterRequest(status: .notDetermined))
    }

    func testDeniedAndRestrictedOpenSettings() {
        XCTAssertEqual(MicrophonePermissionPolicy.action(for: .denied), .openSettings)
        XCTAssertEqual(MicrophonePermissionPolicy.action(for: .restricted), .openSettings)
        XCTAssertTrue(MicrophonePermissionPolicy.shouldOpenSettingsAfterRequest(status: .denied))
        XCTAssertTrue(MicrophonePermissionPolicy.shouldOpenSettingsAfterRequest(status: .restricted))
    }

    func testAuthorizedOnlyRefreshesState() {
        XCTAssertEqual(MicrophonePermissionPolicy.action(for: .authorized), .refresh)
        XCTAssertFalse(MicrophonePermissionPolicy.shouldOpenSettingsAfterRequest(status: .authorized))
    }
}
