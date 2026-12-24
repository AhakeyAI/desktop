import XCTest
@testable import AhaKeyConfigShared

final class StudioKeyboardPreviewStateTests: XCTestCase {
    func testLongPowerOffAndShortPowerBootPreserveMode() throws {
        var state = StudioKeyboardPreviewState(mode: 2)
        let off = try XCTUnwrap(state.send(.longPower))
        XCTAssertEqual(state.scene, .shuttingDown)
        state.send(.advance(revision: off.revision))
        XCTAssertEqual(state.scene, .off)
        XCTAssertFalse(state.powered)
        let boot = try XCTUnwrap(state.send(.shortPower))
        XCTAssertEqual(boot.milliseconds, 300)
        XCTAssertEqual(state.mode, 2)
        XCTAssertEqual(state.scene, .boot)
        let connect = try XCTUnwrap(state.send(.advance(revision: boot.revision)))
        XCTAssertEqual(state.scene, .reconnecting)
        let daily = try XCTUnwrap(state.send(.advance(revision: connect.revision)))
        XCTAssertEqual(state.scene, .daily)
        state.send(.advance(revision: daily.revision))
        XCTAssertEqual(state.scene, .artwork)
        XCTAssertEqual(state.mode, 2)
    }

    func testSystemSelectionNoOffersWindowsAndYesReturnsToCurrentMode() throws {
        var state = StudioKeyboardPreviewState(mode: 2)
        state.send(.selectSystem)
        XCTAssertEqual(state.scene, .system(.mac))
        state.send(.answerSystem(false))
        XCTAssertEqual(state.scene, .system(.windows))
        let daily = try XCTUnwrap(state.send(.answerSystem(true)))
        XCTAssertEqual(state.computer, .windows)
        XCTAssertEqual(state.scene, .daily)
        state.send(.advance(revision: daily.revision))
        XCTAssertEqual(state.scene, .artwork)
        XCTAssertEqual(state.mode, 2)
    }
}
