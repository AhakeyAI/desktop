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

final class SystemPermissionProbeTests: XCTestCase {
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

    private func snapshot() -> SystemPermissionSnapshot {
        .init(nonce: "request", executablePath: "/Applications/Current.app/Contents/MacOS/AhaKeyConfig",
              bundleIdentifier: "test.current", microphone: .authorized, bluetooth: .authorized,
              speech: .authorized, inputMonitoring: true, accessibility: true, postEvents: true)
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
}
