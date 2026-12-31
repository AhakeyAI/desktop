import XCTest
@testable import AhaKeyConfig

final class InputMonitoringPermissionPolicyTests: XCTestCase {
    func testOverlappingAccessUsesLiveListenerWithoutRequiringSettingsWindow() {
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: true,
            accessibility: true, visibleSwitch: nil, canListen: { true }), .available)
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: true,
            accessibility: true, visibleSwitch: nil, canListen: { false }), .denied)
    }

    func testVisibleSwitchOffWinsOverAccessibilityAndEventPreflight() {
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: true,
            accessibility: true, visibleSwitch: false, canListen: { true }), .denied)
    }

    func testEnabledSwitchStillNeedsSystemAccess() {
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: false,
            accessibility: true, visibleSwitch: true, canListen: { true }), .needsRestart)
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: true,
            accessibility: true, visibleSwitch: true, canListen: { false }), .enabled)
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: false,
            accessibility: false, visibleSwitch: nil, canListen: { true }), .denied)
    }

    func testInputMonitoringAloneIsUnambiguous() {
        XCTAssertEqual(InputMonitoringPermissionPolicy.state(listenEventAccess: true,
            accessibility: false, visibleSwitch: nil, canListen: { false }), .enabled)
    }

    func testPartialControlCannotAppearFullyReady() {
        XCTAssertTrue(VoicePermissionReadiness.isControlLimited(accessibility: true, postEvents: false))
        XCTAssertTrue(VoicePermissionReadiness.isControlLimited(accessibility: false, postEvents: true))
        XCTAssertFalse(VoicePermissionReadiness.isControlLimited(accessibility: false, postEvents: false))
        XCTAssertFalse(VoicePermissionReadiness.isControlLimited(accessibility: true, postEvents: true))
    }

    func testDiagnosticReadinessRequiresBothSpeechAndRunningRelay() {
        XCTAssertEqual(VoicePermissionReadiness.resolve(restart: false, speechReady: true,
            keyboardAccess: false, listening: false, hasRoute: true), .needsKeyboardAccess)
        XCTAssertEqual(VoicePermissionReadiness.resolve(restart: false, speechReady: true,
            keyboardAccess: true, listening: false, hasRoute: true), .waitingForListener)
        XCTAssertEqual(VoicePermissionReadiness.resolve(restart: false, speechReady: false,
            keyboardAccess: true, listening: true, hasRoute: true), .needsSpeech)
        XCTAssertEqual(VoicePermissionReadiness.resolve(restart: false, speechReady: true,
            keyboardAccess: true, listening: true, hasRoute: false), .manualOnly)
        XCTAssertEqual(VoicePermissionReadiness.resolve(restart: true, speechReady: true,
            keyboardAccess: true, listening: true, hasRoute: true), .needsRestart)
        XCTAssertEqual(VoicePermissionReadiness.resolve(restart: false, speechReady: true,
            keyboardAccess: true, listening: true, hasRoute: true), .ready)
    }
}
