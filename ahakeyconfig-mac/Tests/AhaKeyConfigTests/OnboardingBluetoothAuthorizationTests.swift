import XCTest
@testable import AhaKeyConfig

final class OnboardingBluetoothAuthorizationTests: XCTestCase {
    func testGrantedBluetoothPermissionIsNotBlockedByRadioOrAgentOwnership() {
        let state = AhaKeyOnboardingPermissionState(bluetoothPermissionGranted: true, bluetoothPoweredOn: false,
            inputMonitoringGranted: true, accessibilityGranted: true, microphoneGranted: true,
            speechRecognitionGranted: true, siriEnabled: true, dictationEnabled: true,
            voiceSummary: "", speechSummary: "", isRecording: false, transcriptPreview: "",
            lastCommittedText: "", speechStatusMessage: "")
        XCTAssertFalse(state.bluetoothReady)
        XCTAssertTrue(state.allPermissionsGranted,
            "An authorized Bluetooth permission must not remain unchecked just because the app has no powered-on BLE manager")
    }
}
