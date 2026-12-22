import AhaKeyConfigShared
import XCTest
@testable import AhaKeyConfig

final class FirmwareUpdateManagerTests: XCTestCase {
    private var release: FirmwareReleaseCatalog.Entry {
        .init(key: "x1-c582-hw1-p1-1.0.0-r002", displayName: "1.0.0-r002", hardware: "x1-c582-hw1",
              protocolProfile: "p1", capabilities: [.ordinaryKeys], minimumDesktop: "0.2.3",
              desktopVariants: ["legacy-macos"], visibility: .user, channel: .stable, releaseOrder: 2,
              automaticUpdate: true, recommended: true, recoverySafe: false, limitations: [], artifact: nil)
    }

    @MainActor
    func testDismissalSurvivesReconnectAndVerifiedRemoteRefreshPrecedesCache() async {
        var calls = 0
        let next = release
        let manager = FirmwareUpdateManager { _ in
            calls += 1
            return FirmwareReleaseLookup(revision: 14, release: next)
        }
        await manager.check(catalogKey: nil)
        XCTAssertEqual(calls, 0)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        manager.dismiss()
        await manager.check(catalogKey: nil)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(calls, 2, "A same-revision cache hit still requires the verified remote lookup first")
        XCTAssertNil(manager.availableRelease)
        await manager.check(catalogKey: "another-current")
        XCTAssertEqual(calls, 3)
        XCTAssertNil(manager.availableRelease)
    }

    @MainActor
    func testUndismissedUpdateReturnsWhenSameDeviceFirmwareReconnects() async {
        var calls = 0
        let next = release
        let manager = FirmwareUpdateManager { _ in
            calls += 1
            return FirmwareReleaseLookup(revision: 14, release: next)
        }
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        await manager.check(catalogKey: nil)
        XCTAssertNil(manager.availableRelease)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        XCTAssertEqual(calls, 2)
    }

    @MainActor
    func testSameProcessRemoteRevisionChangePromotesCachedNilWithoutManualRefresh() async {
        var revisions = [14, 15]
        var calls = 0
        let next = release
        let manager = FirmwareUpdateManager { _ in
            let revision = revisions[min(calls, revisions.count - 1)]
            calls += 1
            return FirmwareReleaseLookup(revision: revision, release: revision == 15 ? next : nil)
        }
        await manager.check(catalogKey: "current")
        XCTAssertNil(manager.availableRelease)
        await manager.check(catalogKey: "current")
        XCTAssertEqual(manager.availableRelease?.key, next.key)
        XCTAssertEqual(calls, 2)
        revisions = []
    }

    @MainActor
    func testOlderSameKeyResultCannotRestoreRevokedRelease() async {
        var continuations: [Int: CheckedContinuation<FirmwareReleaseLookup, Never>] = [:]
        var calls = 0
        let next = release
        let manager = FirmwareUpdateManager { _ in
            let call = calls
            calls += 1
            return await withCheckedContinuation { continuations[call] = $0 }
        }
        let older = Task { await manager.check(catalogKey: "current") }
        while continuations[0] == nil { await Task.yield() }
        let newer = Task { await manager.check(catalogKey: "current") }
        while continuations[1] == nil { await Task.yield() }
        continuations[1]?.resume(returning: FirmwareReleaseLookup(revision: 15, release: nil))
        await newer.value
        XCTAssertNil(manager.availableRelease)
        continuations[0]?.resume(returning: FirmwareReleaseLookup(revision: 14, release: next))
        await older.value
        XCTAssertNil(manager.availableRelease)
    }

    @MainActor
    func testLateResultFromDisconnectedKeyboardCannotShowNotification() async {
        var continuation: CheckedContinuation<FirmwareReleaseLookup, Never>?
        let manager = FirmwareUpdateManager { _ in
            await withCheckedContinuation { continuation = $0 }
        }
        let task = Task { await manager.check(catalogKey: "old-device") }
        while continuation == nil { await Task.yield() }
        await manager.check(catalogKey: nil)
        continuation?.resume(returning: FirmwareReleaseLookup(revision: 14, release: release))
        await task.value
        XCTAssertNil(manager.availableRelease)
    }
}
