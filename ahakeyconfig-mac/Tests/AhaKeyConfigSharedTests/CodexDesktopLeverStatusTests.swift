import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class CodexDesktopLeverStatusTests: XCTestCase {
    func testExplicitPauseIsUnmanagedWhileUnverifiedAutomaticIsNotSynchronized() {
        XCTAssertEqual(CodexDesktopLeverStatus.resolvePhase(working: false, capacityLimited: false,
            managementEnabled: true, controlEnabled: false, hint: .verifiedAutomatic, outcomes: [.unmanaged]), .notManaged)
        XCTAssertEqual(CodexDesktopLeverStatus.resolvePhase(working: false, capacityLimited: false,
            managementEnabled: true, controlEnabled: true, hint: .verifiedAutomatic, outcomes: [.unmanaged]), .notSynchronized)
    }
}
