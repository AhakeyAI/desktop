import XCTest
@testable import AhaKeyConfig

final class InputMonitoringPermissionPolicyTests: XCTestCase {
    func testAccessibilityAloneDoesNotConfirmInputMonitoring() {
        XCTAssertFalse(InputMonitoringPermissionPolicy.isGranted(
            listenEventAccess: true, accessibility: true, confirmed: false))
        XCTAssertTrue(InputMonitoringPermissionPolicy.needsConfirmation(
            listenEventAccess: true, accessibility: true, confirmed: false))
    }

    func testInputMonitoringAloneIsAlreadyUnambiguous() {
        XCTAssertTrue(InputMonitoringPermissionPolicy.isGranted(
            listenEventAccess: true, accessibility: false, confirmed: false))
        XCTAssertFalse(InputMonitoringPermissionPolicy.needsConfirmation(
            listenEventAccess: true, accessibility: false, confirmed: false))
    }

    func testUserConfirmationAcceptsOverlapAndMissingAccessNeverGrants() {
        XCTAssertTrue(InputMonitoringPermissionPolicy.isGranted(
            listenEventAccess: true, accessibility: true, confirmed: true))
        XCTAssertFalse(InputMonitoringPermissionPolicy.isGranted(
            listenEventAccess: false, accessibility: true, confirmed: true))
        XCTAssertFalse(InputMonitoringPermissionPolicy.needsConfirmation(
            listenEventAccess: false, accessibility: true, confirmed: false))
    }
}
