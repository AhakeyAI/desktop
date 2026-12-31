import XCTest
import Combine
@testable import AhaKeyConfig

private actor PermissionProbeReadFixture {
    var calls = 0
    let started: XCTestExpectation
    var pending: CheckedContinuation<SystemPermissionSnapshot?, Never>?
    init(_ started: XCTestExpectation) { self.started = started }
    func read() async -> SystemPermissionSnapshot? {
        calls += 1
        return await withCheckedContinuation { continuation in
            pending = continuation
            started.fulfill()
        }
    }
    func complete(_ value: SystemPermissionSnapshot?) { pending?.resume(returning: value); pending = nil }
}

private actor RepeatedPermissionReadFixture {
    var calls = 0
    let values: [SystemPermissionSnapshot]
    init(_ values: [SystemPermissionSnapshot]) { self.values = values }
    func read() -> SystemPermissionSnapshot? {
        let value = values[min(calls, values.count - 1)]
        calls += 1
        return value
    }
}

private actor ManualPermissionReadFixture {
    let started: XCTestExpectation
    let next: SystemPermissionSnapshot
    var calls = 0
    var pending: CheckedContinuation<SystemPermissionSnapshot?, Never>?
    init(started: XCTestExpectation, next: SystemPermissionSnapshot) { self.started = started; self.next = next }
    func read() async -> SystemPermissionSnapshot? {
        calls += 1
        guard calls == 1 else { return next }
        return await withCheckedContinuation { pending = $0; started.fulfill() }
    }
    func finish(_ value: SystemPermissionSnapshot) { pending?.resume(returning: value); pending = nil }
}

final class SystemPermissionProbeTests: XCTestCase {
    @MainActor
    func testManualCheckReadsAgainAfterAnOlderBackgroundRead() async {
        let granted = snapshot()
        let denied = SystemPermissionSnapshot(nonce: "old", executablePath: granted.executablePath,
            bundleIdentifier: granted.bundleIdentifier, microphone: .denied, bluetooth: granted.bluetooth,
            speech: granted.speech, inputMonitoring: granted.inputMonitoring,
            accessibility: granted.accessibility, postEvents: granted.postEvents)
        let started = expectation(description: "background started")
        let reader = ManualPermissionReadFixture(started: started, next: granted)
        var stored: SystemPermissionSnapshot?
        let probe = SystemPermissionProbe(read: { await reader.read() }, store: { stored = $0 })
        let background = Task { await probe.refresh() }
        await fulfillment(of: [started], timeout: 2)
        let manual = Task { await probe.refresh(force: true, afterPendingRead: true) }
        await Task.yield()
        await reader.finish(denied)
        _ = await background.value
        let result = await manual.value
        let calls = await reader.calls
        XCTAssertEqual(calls, 2, "Manual checks cannot reuse an authorization sample begun before the click")
        XCTAssertEqual(result?.microphone, .authorized)
        XCTAssertEqual(probe.latest?.microphone, .authorized)
        XCTAssertEqual(stored?.microphone, .authorized)
    }

    @MainActor
    func testBackgroundChecksIgnoreNonceChangesAndDoNotRedrawUnchangedPermissions() async {
        let initial = snapshot()
        let next = SystemPermissionSnapshot(nonce: "new request", executablePath: initial.executablePath,
            bundleIdentifier: initial.bundleIdentifier, microphone: initial.microphone, bluetooth: initial.bluetooth,
            speech: initial.speech, inputMonitoring: initial.inputMonitoring,
            accessibility: initial.accessibility, postEvents: initial.postEvents)
        let revoked = SystemPermissionSnapshot(nonce: "revoked request", executablePath: initial.executablePath,
            bundleIdentifier: initial.bundleIdentifier, microphone: .denied, bluetooth: initial.bluetooth,
            speech: initial.speech, inputMonitoring: initial.inputMonitoring,
            accessibility: initial.accessibility, postEvents: initial.postEvents)
        let reader = RepeatedPermissionReadFixture([initial, next, revoked])
        var now = Date(timeIntervalSince1970: 100), publications = 0, stores = 0
        let probe = SystemPermissionProbe(read: { await reader.read() }, store: { _ in stores += 1 }, now: { now })
        let subscription = probe.objectWillChange.sink { publications += 1 }
        await probe.refresh()
        publications = 0
        now.addTimeInterval(3)
        await probe.refresh()
        XCTAssertEqual(stores, 2, "New responses are checked and stored even when UI values match")
        XCTAssertEqual(publications, 0, "Silent refresh must not flash a spinner or redraw for a new nonce")
        now.addTimeInterval(3)
        await probe.refresh()
        XCTAssertEqual(probe.latest?.microphone, .denied)
        XCTAssertEqual(publications, 1, "A real permission change is published once")
        withExtendedLifetime(subscription) {}
    }
    func testSettingsToggleCanConfirmGrantWithoutAnAdditionalPermissionRequest() {
        XCTAssertTrue(PermissionGrantEvidence.isGranted(system: false, settings: true))
        XCTAssertTrue(PermissionGrantEvidence.isGranted(system: true, settings: nil))
        XCTAssertFalse(PermissionGrantEvidence.isGranted(system: false, settings: false))
        XCTAssertFalse(PermissionGrantEvidence.isGranted(system: false, settings: nil))
    }

    func testVisibleSwitchChangeRequiresNewSnapshotEvenWhenListenEventPreflightIsUnchanged() {
        var state = snapshot()
        var next = state
        state.inputMonitoringSwitch = true
        next.inputMonitoringSwitch = false
        XCTAssertFalse(state.hasSamePermissions(as: next))
    }

    func testSettingsPanesDoNotShareTheirToggleEvidence() {
        XCTAssertTrue(SystemSettingsPermissionKind.accessibility.windowTitles.contains("系统与 App 保护覆盖"))
        XCTAssertTrue(SystemSettingsPermissionKind.accessibility.windowTitles.contains("System & App Protection Override"))
        XCTAssertTrue(SystemSettingsPermissionKind.inputMonitoring.windowTitles.contains("输入监控"))
        XCTAssertFalse(SystemSettingsPermissionKind.inputMonitoring.windowTitles.contains("辅助功能"))
        XCTAssertTrue(SystemSettingsPermissionKind.accessibility.windowTitles.contains("辅助功能"))
        XCTAssertFalse(SystemSettingsPermissionKind.accessibility.windowTitles.contains("输入监控"))
    }

    private func snapshot() -> SystemPermissionSnapshot {
        .init(nonce: "request", executablePath: "/Applications/Current.app/Contents/MacOS/AhaKeyConfig",
              bundleIdentifier: "test.current", microphone: .authorized, bluetooth: .authorized,
              speech: .authorized, inputMonitoring: true, accessibility: true, postEvents: true)
    }

    func testResponseMustBelongToThisCheckAndThisExactApplication() throws {
        let value = snapshot(), bytes = try JSONEncoder().encode(value)
        let executable = URL(fileURLWithPath: value.executablePath)
        XCTAssertEqual(SystemPermissionSnapshot.decode(bytes, nonce: value.nonce, executable: executable,
            bundleIdentifier: value.bundleIdentifier), value)
        XCTAssertNil(SystemPermissionSnapshot.decode(bytes, nonce: "older-check", executable: executable,
            bundleIdentifier: value.bundleIdentifier))
        XCTAssertNil(SystemPermissionSnapshot.decode(bytes, nonce: value.nonce,
            executable: URL(fileURLWithPath: "/Applications/Old Copy.app/Contents/MacOS/AhaKeyConfig"),
            bundleIdentifier: value.bundleIdentifier))
        XCTAssertNil(SystemPermissionSnapshot.decode(bytes, nonce: value.nonce, executable: executable,
            bundleIdentifier: "another.application"))
        XCTAssertNil(SystemPermissionSnapshot.decode(Data("bad data".utf8), nonce: value.nonce,
            executable: executable, bundleIdentifier: value.bundleIdentifier))
    }

    @MainActor
    func testConcurrentAutomaticAndManualChecksCoalesceWithoutBlockingUI() async {
        let started = expectation(description: "probe started")
        let fixture = PermissionProbeReadFixture(started)
        var stored: SystemPermissionSnapshot?
        let probe = SystemPermissionProbe(read: { await fixture.read() }, store: { stored = $0 })
        let first = Task { await probe.refresh(force: true) }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(probe.isChecking)
        let second = Task { await probe.refresh(force: true) }
        await Task.yield()
        let value = snapshot()
        await fixture.complete(value)
        let result1 = await first.value, result2 = await second.value
        XCTAssertEqual(result1, value)
        XCTAssertEqual(result2, value)
        XCTAssertEqual(stored, value)
        XCTAssertFalse(probe.isChecking)
        let cached = await probe.refresh()
        XCTAssertEqual(cached, value)
        let calls = await fixture.calls
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testProbeFailureDoesNotInventAStatusOrOverwriteKnownPermissions() async {
        var writes = 0
        let probe = SystemPermissionProbe(read: { nil }, store: { _ in writes += 1 })
        let result = await probe.refresh(force: true)
        XCTAssertNil(result)
        XCTAssertNil(probe.latest)
        XCTAssertNotNil(probe.lastFailure)
        XCTAssertEqual(writes, 0)
    }
}
