import XCTest
import AVFoundation
@testable import AhaKeyConfig

final class MicrophonePermissionPolicyTests: XCTestCase {
    func testMicrophonePermissionActionForEachAuthorizationStatus() {
        let cases: [(AVAuthorizationStatus, MicrophonePermissionAction)] = [
            (.notDetermined, .request), (.denied, .openSettings),
            (.restricted, .openSettings), (.authorized, .refresh)
        ]
        for (status, expected) in cases {
            XCTAssertEqual(MicrophonePermissionPolicy.action(for: status), expected, "status \(status.rawValue)")
            XCTAssertEqual(MicrophonePermissionPolicy.shouldOpenSettingsAfterRequest(status: status),
                           expected == .openSettings, "status \(status.rawValue)")
        }
    }
}
