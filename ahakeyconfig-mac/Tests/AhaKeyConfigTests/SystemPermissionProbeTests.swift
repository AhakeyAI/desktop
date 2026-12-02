import XCTest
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

final class SystemPermissionProbeTests: XCTestCase {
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
