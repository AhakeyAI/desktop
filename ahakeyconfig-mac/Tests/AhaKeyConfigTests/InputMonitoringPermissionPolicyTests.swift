import XCTest
@testable import AhaKeyConfig

final class InputMonitoringPermissionPolicyTests: XCTestCase {
    func testInputMonitoringRequiresAccessAndConfirmationWhenAccessibilityOverlaps() {
        let cases: [(listen: Bool, accessibility: Bool, confirmed: Bool, granted: Bool, needsConfirmation: Bool)] = [
            (true, true, false, false, true),
            (true, false, false, true, false),
            (true, true, true, true, false),
            (false, true, true, false, false),
            (false, true, false, false, false)
        ]
        for (listen, accessibility, confirmed, granted, needsConfirmation) in cases {
            let context = "listen=\(listen), accessibility=\(accessibility), confirmed=\(confirmed)"
            XCTAssertEqual(InputMonitoringPermissionPolicy.isGranted(
                listenEventAccess: listen, accessibility: accessibility, confirmed: confirmed), granted, context)
            XCTAssertEqual(InputMonitoringPermissionPolicy.needsConfirmation(
                listenEventAccess: listen, accessibility: accessibility, confirmed: confirmed), needsConfirmation, context)
        }
    }
}
