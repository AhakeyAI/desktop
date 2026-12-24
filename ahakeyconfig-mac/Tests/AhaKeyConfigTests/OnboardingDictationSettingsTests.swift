import XCTest
@testable import AhaKeyConfig

final class OnboardingDictationSettingsTests: XCTestCase {
    func testDictationSettingsActionRemainsAvailableWhenEnabled() {
        XCTAssertEqual(state(dictationEnabled: false).dictationActionTitle,
            NSLocalizedString("申请开启", comment: ""))
        XCTAssertEqual(state(dictationEnabled: true).dictationActionTitle,
            NSLocalizedString("打开设置", comment: ""))
    }

    private func state(dictationEnabled: Bool) -> AhaKeyOnboardingPermissionState {
        AhaKeyOnboardingPermissionState(bluetoothPermissionGranted: true, bluetoothPoweredOn: true,
            inputMonitoringGranted: true, accessibilityGranted: true, microphoneGranted: true,
            speechRecognitionGranted: true, siriEnabled: true, dictationEnabled: dictationEnabled,
            voiceSummary: "", speechSummary: "", isRecording: false, transcriptPreview: "",
            lastCommittedText: "", speechStatusMessage: "")
    }
}
