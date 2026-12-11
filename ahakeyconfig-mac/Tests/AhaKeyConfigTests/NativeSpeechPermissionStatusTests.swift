import XCTest
@testable import AhaKeyConfig

@MainActor
final class NativeSpeechPermissionStatusTests: XCTestCase {
    func testReadyStatusDoesNotDependOnSiri() {
        let message = NativeSpeechTranscriptionService.permissionStatusMessage(
            microphoneGranted: true,
            speechRecognitionGranted: true,
            microphoneNeedsRestart: false,
            speechNeedsRestart: false,
            dictationEnabled: true,
            hasActiveCapture: false
        )
        XCTAssertEqual(message, NSLocalizedString("苹果原生转写已就绪，按一次语音键开始，再按一次结束。", comment: ""))
    }

    func testMissingDictationStillExplainsMissingNativeSpeechRequirements() {
        let message = NativeSpeechTranscriptionService.permissionStatusMessage(
            microphoneGranted: true,
            speechRecognitionGranted: true,
            microphoneNeedsRestart: false,
            speechNeedsRestart: false,
            dictationEnabled: false,
            hasActiveCapture: false
        )
        XCTAssertEqual(message, NSLocalizedString("还缺苹果原生语音权限，请先打开麦克风、语音转写与听写。", comment: ""))
    }
}
