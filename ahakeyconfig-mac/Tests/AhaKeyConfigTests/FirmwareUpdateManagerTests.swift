import AhaKeyConfigShared
import XCTest
@testable import AhaKeyConfig

final class FirmwareUpdateManagerTests: XCTestCase {
    private var release: FirmwareReleaseCatalog.Entry {
        .init(key: "x1-c582-hw1-p1-1.0.0-r002", displayName: "1.0.0-r002", hardware: "x1-c582-hw1",
              protocolProfile: "p1", capabilities: [.ordinaryKeys], minimumDesktop: "0.2.3",
              desktopVariants: ["legacy-macos"], visibility: .user, channel: .stable, releaseOrder: 2,
              recommended: true, recoverySafe: false, limitations: [], artifact: nil)
    }

    @MainActor
    func testDismissalSurvivesReconnectAndChecksOnlyOncePerIdentity() async {
        var calls = 0
        let next = release
        let manager = FirmwareUpdateManager { _ in calls += 1; return next }
        await manager.check(catalogKey: nil)
        XCTAssertEqual(calls, 0)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        manager.dismiss()
        await manager.check(catalogKey: nil)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(calls, 1)
        XCTAssertNil(manager.availableRelease)
        await manager.check(catalogKey: "another-current")
        XCTAssertEqual(calls, 2)
        XCTAssertNil(manager.availableRelease)
    }

    @MainActor
    func testUndismissedUpdateReturnsWhenSameDeviceFirmwareReconnects() async {
        var calls = 0
        let next = release
        let manager = FirmwareUpdateManager { _ in calls += 1; return next }
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        await manager.check(catalogKey: nil)
        XCTAssertNil(manager.availableRelease)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testLateResultFromDisconnectedKeyboardCannotShowNotification() async {
        var continuation: CheckedContinuation<FirmwareReleaseCatalog.Entry?, Never>?
        let manager = FirmwareUpdateManager { _ in
            await withCheckedContinuation { continuation = $0 }
        }
        let task = Task { await manager.check(catalogKey: "old-device") }
        while continuation == nil { await Task.yield() }
        await manager.check(catalogKey: nil)
        continuation?.resume(returning: release)
        await task.value
        XCTAssertNil(manager.availableRelease)
    }
}
