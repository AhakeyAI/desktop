import XCTest
@testable import AhaKeyConfig

final class PermissionFlowCoordinatorTests: XCTestCase {
    @MainActor
    func testWaitForIdleFinishesOnlyAfterEveryRequestEnds() async {
        let coordinator = PermissionFlowCoordinator()
        let bluetooth = coordinator.begin(.bluetooth)
        let microphone = coordinator.begin(.microphone)
        let waiting = Task { await coordinator.waitForIdle() }
        await Task.yield()
        XCTAssertTrue(coordinator.isRequestInFlight)
        coordinator.end(bluetooth)
        await Task.yield()
        XCTAssertTrue(coordinator.isRequestInFlight)
        coordinator.end(microphone)
        await waiting.value
        XCTAssertFalse(coordinator.isRequestInFlight)
        XCTAssertTrue(coordinator.activeRequests.isEmpty)
    }

    func testBluetoothGuideUsesBluetoothSettingsAndSnapshot() {
        XCTAssertEqual(GuidedSystemPermission.bluetooth.settingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
        let snapshot = SystemPermissionSnapshot(nonce: "test", executablePath: "/test", bundleIdentifier: "test",
            microphone: .authorized, bluetooth: .authorized, speech: .authorized,
            inputMonitoring: true, accessibility: true, postEvents: true)
        XCTAssertTrue(GuidedSystemPermission.bluetooth.granted(in: snapshot))
    }
}
