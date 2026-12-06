import XCTest
@testable import AhaKeyConfig

final class PermissionRequestRefreshTests: XCTestCase {
    @MainActor
    func testRequestCompletionWaitsForNewSnapshotBeforeUpdatingDisplayedGrant() async {
        let previous = SystemPermissionStatusCache.latest ?? .capture(nonce: "restore")
        defer { SystemPermissionStatusCache.store(previous) }
        func snapshot(_ microphone: SystemPermissionSnapshot.Authorization) -> SystemPermissionSnapshot {
            .init(nonce: "test", executablePath: "/test", bundleIdentifier: "test",
                  microphone: microphone, bluetooth: .authorized, speech: .authorized,
                  inputMonitoring: true, accessibility: true, postEvents: true)
        }
        SystemPermissionStatusCache.store(snapshot(.denied))
        var refreshed = false
        let service = NativeSpeechTranscriptionService(permissionStatusRefresh: {
            await Task.yield()
            SystemPermissionStatusCache.store(snapshot(.authorized))
            refreshed = true
        })
        service.refreshPermissions()
        XCTAssertFalse(service.microphoneGranted)
        await service.refreshAfterPermissionRequest()
        XCTAssertTrue(refreshed)
        XCTAssertTrue(service.microphoneGranted, "Request completion must consume the fresh snapshot, not the cached denial")
    }
}
