import XCTest
@testable import AhaKeyConfigShared

final class DeviceStateReducerTests: XCTestCase {
    private let sampleStatus = DeviceStateEvent.fullStatus(
        battery: 87, firmwareMain: 1, firmwareSub: 2,
        workMode: 2, lightMode: 1, switchState: 0,
        brightness: 35, activePictureSet: 0
    )

    func testProtocolBatteryCanRiseFallAndReportActualZero() {
        var core = CoreDeviceSnapshot()
        let diagnostics = DeviceDiagnosticsSnapshot()
        for level in [85, 84, 90, 0] {
            let status = DeviceStateEvent.fullStatus(battery: level, firmwareMain: 1, firmwareSub: 2,
                workMode: 2, lightMode: 1, switchState: 0, brightness: 35, activePictureSet: 0)
            core = DeviceStateReducer.apply(status, core: core, diagnostics: diagnostics).core
            let afterStandard = DeviceStateReducer.apply(.battery(66), core: core, diagnostics: diagnostics)
            XCTAssertEqual(afterStandard.core, core)
            XCTAssertEqual(afterStandard.core.batteryLevel, level)
        }
    }

    func testInvalidBatteryCannotReplaceOrEstablishProtocolReadback() {
        let diagnostics = DeviceDiagnosticsSnapshot()
        var core = DeviceStateReducer.apply(.battery(42), core: CoreDeviceSnapshot(), diagnostics: diagnostics).core
        for level in [-1, 101, 255] {
            let status = DeviceStateEvent.fullStatus(battery: level, firmwareMain: 1, firmwareSub: 2,
                workMode: 2, lightMode: 1, switchState: 0, brightness: 35, activePictureSet: 0)
            core = DeviceStateReducer.apply(status, core: core, diagnostics: diagnostics).core
            XCTAssertEqual(core.batteryLevel, 42)
            XCTAssertFalse(core.hasProtocolBatteryReadback)
            core = DeviceStateReducer.apply(.battery(level), core: core, diagnostics: diagnostics).core
            XCTAssertEqual(core.batteryLevel, 42)
        }
        core = DeviceStateReducer.apply(.battery(41), core: core, diagnostics: diagnostics).core
        XCTAssertEqual(core.batteryLevel, 41)
        core = DeviceStateReducer.apply(sampleStatus, core: core, diagnostics: diagnostics).core
        core = DeviceStateReducer.apply(.battery(255), core: core, diagnostics: diagnostics).core
        XCTAssertEqual(core.batteryLevel, 87)
        XCTAssertTrue(core.hasProtocolBatteryReadback)
    }
}
