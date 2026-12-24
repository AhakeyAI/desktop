import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioTaskLightMonitorTests: XCTestCase {
    private func overview(state: UInt8 = 1, reference: String = "a", mode: UInt8 = 1) -> WS3TaskOverview {
        WS3TaskOverview.decode(Data("""
        {"connected":true,"tasks":[{"slot":1,"client":"codex","reference":"\(String(repeating: reference, count: 64))","state":\(state)}],"unrepresentedEvents":0,"requestedMode":\(mode)}
        """.utf8))!
    }
    func testLateExitFromOldForegroundTaskCannotClearNewForegroundSnapshot() {
        let model = StudioTaskLightMonitor()
        let old = model.beginObservation()
        let current = model.beginObservation()
        model.observe(overview(), revision: 1, at: 1)
        model.endObservation(old)
        XCTAssertNotNil(model.animation)
        model.endObservation(current)
        XCTAssertNil(model.animation)
    }
}
