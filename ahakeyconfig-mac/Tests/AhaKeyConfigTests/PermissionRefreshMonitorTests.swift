import AppKit
import XCTest
@testable import AhaKeyConfig

final class PermissionRefreshMonitorTests: XCTestCase {
    @MainActor
    func testGrantAndRevocationUpdateWhileSystemSettingsRemainsActive() {
        let app = NotificationCenter(), workspace = NotificationCenter()
        var systemGranted = false, displayed = false
        let monitor = PermissionRefreshMonitor(notifications: app, workspaceNotifications: workspace,
            schedule: { _ in {} }, refresh: { _ in displayed = systemGranted })
        monitor.start()
        XCTAssertFalse(displayed)
        systemGranted = true
        workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        XCTAssertTrue(displayed, "Returning to or restarting the app must not be required")
        systemGranted = false
        app.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        XCTAssertFalse(displayed)
        monitor.stop()
        systemGranted = true
        workspace.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
        XCTAssertFalse(displayed, "Closing the panel must remove its event observers")
    }

    @MainActor
    func testPeriodicFallbackAndManualCheckShareReaderAndStopWithPanel() throws {
        var tick: (() -> Void)?, cancellationCount = 0
        var systemGranted = false, displayed = false, forcedReads = 0
        let monitor = PermissionRefreshMonitor(notifications: NotificationCenter(), workspaceNotifications: NotificationCenter(),
            schedule: { action in tick = action; return { cancellationCount += 1 } },
            refresh: { forced in displayed = systemGranted; if forced { forcedReads += 1 } })
        monitor.start()
        monitor.start()
        XCTAssertEqual(forcedReads, 1)
        systemGranted = true
        try XCTUnwrap(tick)()
        XCTAssertTrue(displayed, "An open panel must detect changes without any activation event")
        systemGranted = false
        monitor.recheck()
        XCTAssertFalse(displayed)
        XCTAssertEqual(forcedReads, 2)
        monitor.stop()
        XCTAssertEqual(cancellationCount, 1)
        systemGranted = true
        tick?()
        XCTAssertFalse(displayed, "A queued timer callback after close must be ignored")
        let stoppedTick = try XCTUnwrap(tick)
        monitor.start()
        XCTAssertTrue(displayed)
        systemGranted = false
        stoppedTick()
        XCTAssertTrue(displayed, "A previous panel's timer must not act on a reopened panel")
        tick?()
        XCTAssertFalse(displayed)
        monitor.stop()
    }
}
