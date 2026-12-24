import XCTest
import AVFoundation
import Speech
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
        var status = AVAuthorizationStatus.denied
        let service = NativeSpeechTranscriptionService(permissionStatusRefresh: {
            await Task.yield()
            SystemPermissionStatusCache.store(snapshot(.authorized))
            status = .authorized
            refreshed = true
        }, microphoneAuthorizationStatus: { status })
        service.refreshPermissions()
        XCTAssertFalse(service.microphoneGranted)
        await service.refreshAfterPermissionRequest()
        XCTAssertTrue(refreshed)
        XCTAssertTrue(service.microphoneGranted, "Request completion must consume the fresh snapshot, not the cached denial")
    }

    @MainActor
    func testMicrophoneRequestWaitsForSystemCallbackBeforeRefreshing() async {
        var status = AVAuthorizationStatus.notDetermined
        var requestCompletion: (() -> Void)?
        var refreshed = false
        let service = NativeSpeechTranscriptionService(permissionStatusRefresh: {
            refreshed = true
        }, microphoneAuthorizationStatus: { status }, microphoneAccessRequest: { completion in
            requestCompletion = completion
        })

        let request = Task { await service.requestMicrophonePermission() }
        await Task.yield()
        XCTAssertNotNil(requestCompletion)
        XCTAssertFalse(refreshed)

        status = .authorized
        requestCompletion?()
        await request.value
        XCTAssertTrue(refreshed)
        XCTAssertTrue(service.microphoneGranted)
    }
}
