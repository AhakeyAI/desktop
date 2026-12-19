import AVFoundation
import AhaKeyAudioTapGuard
import XCTest

final class NativeSpeechAudioTapGuardTests: XCTestCase {
    func testInvalidInputFormatReturnsErrorInsteadOfCrashing() {
        let engine = AVAudioEngine()
        var error: NSError?

        let installed = AhaKeyInstallAudioTap(engine.inputNode, AVAudioFormat(), { _, _ in }, &error)

        XCTAssertFalse(installed)
        XCTAssertNotNil(error)
    }
}
