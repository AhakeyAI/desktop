import XCTest
@testable import AhaKeyConfig

final class VoiceProcessingPolicyTests: XCTestCase {
    private let mixed = VoiceProcessingPolicy(shortPressAhaType: true, longPressAhaType: false, longPressThresholdMs: 700)

    func testShortAndLongPressUseTheirCapturedPolicy() {
        let short = VoiceRecordingPolicySnapshot(policy: mixed, gesture: .shortPress, ahaTypeEnabledAtStart: true)
        let long = VoiceRecordingPolicySnapshot(policy: mixed, gesture: .longPress, ahaTypeEnabledAtStart: true)
        XCTAssertTrue(short.usesAhaType)
        XCTAssertFalse(long.usesAhaType)
        XCTAssertFalse(VoiceRecordingPolicySnapshot(policy: mixed, gesture: .shortPress,
            ahaTypeEnabledAtStart: false).usesAhaType)
    }
}
