import XCTest
import CoreGraphics
@testable import AhaKeyConfig

final class VoicePressRouterTests: XCTestCase {
    private func route(_ mode: AhaKeyModeSlot, code: CGKeyCode = 79,
                       modifiers: Set<ShortcutModifier> = [], action: VoiceRouteAction = .macOSDictation) -> VoiceRoute {
        .init(binding: .init(keyCode: code, modifiers: modifiers), action: action, mode: mode, compatibilityLabel: nil)
    }

    func testConfirmedModeChangeDropsOldGestureBeforeAcceptingNewModePress() {
        var router = VoicePressRouter()
        let fn = route(.mode1, action: .functionRelay(appName: "Fn")), voice = route(.mode2)
        XCTAssertEqual(router.keyDown(code: 79, modifiers: [], isRepeat: false, mode: .mode1, routes: [fn, voice]), .route(fn))
        router.invalidateRoutedPresses()
        XCTAssertEqual(router.keyDown(code: 79, modifiers: [], isRepeat: true, mode: .mode2, routes: [fn, voice]), .suppressStalePress)
        XCTAssertEqual(router.keyUp(code: 79), .suppressStalePress)
        XCTAssertEqual(router.keyDown(code: 79, modifiers: [], isRepeat: false, mode: .mode2, routes: [fn, voice]), .route(voice))
        router.invalidateRoutedPresses()
        XCTAssertEqual(router.keyDown(code: 79, modifiers: [], isRepeat: false, mode: .mode1, routes: [fn, voice]), .route(fn))
        XCTAssertEqual(router.keyUp(code: 79), .route(fn))
    }

    func testOrphanReleaseAndRepeatCannotStartRecording() {
        var router = VoicePressRouter()
        let current = route(.mode2)
        XCTAssertEqual(router.keyUp(code: 79), .passThrough)
        XCTAssertEqual(router.keyDown(code: 79, modifiers: [], isRepeat: true, mode: .mode2, routes: [current]), .passThrough)
        XCTAssertEqual(router.keyUp(code: 79), .passThrough)
        XCTAssertEqual(router.keyDown(code: 79, modifiers: [], isRepeat: false, mode: nil, routes: [current]), .passThrough)
        XCTAssertEqual(router.keyUp(code: 79), .passThrough)
    }
}
