import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

final class NativeDesktopTerminationAuthorityTests: XCTestCase {
    func testLateApprovalCannotRegrantOrClaimAutomaticWhileExiting() {
        let status = AgentDeviceStatus(battery: 80, signal: 0, firmwareMain: 1, firmwareSub: 0,
            workMode: 0, lightMode: 1, switchState: 0)
        let profile = FirmwareCapabilityProfile.legacyAfterStatusReadback()
        let active = AhaKeyAgent.approvalReply(status, profile: profile, binding: nil, fresh: true)
        XCTAssertEqual(ApprovalBindingPolicy.effectiveSwitchState(active), 0)
        let exiting = AhaKeyAgent.approvalReply(status, profile: profile, binding: nil, fresh: true, terminating: true)
        XCTAssertTrue(exiting["switchState"] is NSNull)
        XCTAssertEqual(exiting["approvalAutoVerified"] as? Bool, false)
        XCTAssertEqual(exiting["approvalProofComplete"] as? Bool, false)
        XCTAssertEqual(ApprovalBindingPolicy.effectiveSwitchState(exiting), 1)
    }
}
