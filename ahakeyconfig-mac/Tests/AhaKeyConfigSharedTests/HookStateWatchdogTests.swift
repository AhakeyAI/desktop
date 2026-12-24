import XCTest
@testable import AhaKeyConfigShared

final class HookStateWatchdogTests: XCTestCase {
    typealias Input = HookStateWatchdog.Input
    typealias Decision = HookStateWatchdog.Decision

    /// 恰好到达阈值视为超时（与 Agent 原有 elapsed >= threshold 语义一致）。
    func testExactThresholdCountsAsTimeout() {
        XCTAssertEqual(
            HookStateWatchdog.decide(Input(
                lastSentState: 7, elapsedSinceLastHook: 30, timeout: 30,
                isTargetProcessRunning: false
            )),
            .resetToIdle
        )
        XCTAssertEqual(
            HookStateWatchdog.decide(Input(
                lastSentState: 7, elapsedSinceLastHook: 30, timeout: 30,
                isTargetProcessRunning: true
            )),
            .heldProcessAlive
        )
    }
}
