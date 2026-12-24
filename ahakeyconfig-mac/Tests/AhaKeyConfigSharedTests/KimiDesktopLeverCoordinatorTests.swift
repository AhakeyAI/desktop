import XCTest
@testable import AhaKeyConfigShared

final class KimiDesktopLeverCoordinatorTests: XCTestCase {
    private actor Native {
        var authority = KimiDesktopLeverCoordinator.Authority.automatic
        var modes: [KimiDesktopLeverState.Target: KimiDesktopPermissionBridge.Mode] = [:]
        var writes: [KimiDesktopPermissionBridge.Mode] = []
        let state: KimiDesktopLeverState
        init(_ state: KimiDesktopLeverState) { self.state = state }
        func seed(_ target: KimiDesktopLeverState.Target, _ mode: KimiDesktopPermissionBridge.Mode) { modes[target] = mode }
        func physical(_ value: KimiDesktopLeverCoordinator.Authority) { authority = value }
        func read(_ target: KimiDesktopLeverState.Target) throws -> KimiDesktopPermissionBridge.Mode {
            return try XCTUnwrap(modes[target])
        }
        func write(_ lease: KimiDesktopLeverState.Lease, _ expected: KimiDesktopPermissionBridge.Mode,
                   _ desired: KimiDesktopPermissionBridge.Mode) throws -> KimiDesktopPermissionBridge.Receipt {
            XCTAssertTrue(try state.snapshot().leases.contains { $0.operationID == lease.operationID }, "Journal precedes IO")
            guard modes[lease.target] == expected else { throw KimiDesktopPermissionBridge.Failure.conflict(try XCTUnwrap(modes[lease.target])) }
            writes.append(desired)
            modes[lease.target] = desired
            return .init(mode: try XCTUnwrap(modes[lease.target]), attemptedWrite: true)
        }
    }
    private func worker(_ state: KimiDesktopLeverState, _ native: Native) -> KimiDesktopLeverCoordinator {
        .init(state: state, dependencies: .init(authority: { await native.authority }, controlEnabled: { true },
            read: { try await native.read($0) }, write: { lease, expected, desired, _ in try await native.write(lease, expected, desired) }))
    }
    private func setup() throws -> (URL, KimiDesktopLeverState, KimiDesktopLeverState.Target) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let state = KimiDesktopLeverState(directory: root)
        let target = try KimiDesktopLeverState.Target(home: "/tmp/kimi-home", sessionID: "session-A")
        return (root, state, target)
    }
    func testUserChangeSurvivesWorkerRestartAndReconnectionUntilLeverChanges() async throws {
        let (root, state, target) = try setup(); defer { try? FileManager.default.removeItem(at: root) }
        try state.authorize(target, title: "A")
        let native = Native(state); await native.seed(target, .manual)
        let engine = worker(state, native); _ = await engine.reconcile(hint: .automatic, epoch: 1)
        await native.seed(target, .yolo)
        _ = await engine.reconcile(hint: .automatic, epoch: 1, retry: true)
        XCTAssertTrue(try state.snapshot().leases.isEmpty)
        let reopened = worker(state, native)
        _ = await reopened.reconcile(hint: .automatic, epoch: 2)
        let writes = await native.writes; XCTAssertEqual(writes, [.auto])
        await native.physical(.manual); _ = await reopened.reconcile(hint: .manual, epoch: 2)
        let changed = await native.writes; XCTAssertEqual(changed, [.auto, .manual])
    }
    func testShutdownDeadlineCancelsSlowReadAndPreservesRecoveryForNextRun() async throws {
        let (root, state, target) = try setup(); defer { try? FileManager.default.removeItem(at: root) }
        try state.authorize(target, title: "A")
        let lease = try state.prepare(target, baseline: .yolo, intended: .auto)
        XCTAssertTrue(try state.acknowledge(lease))
        let engine = KimiDesktopLeverCoordinator(state: state, dependencies: .init(
            authority: { .unmanaged }, controlEnabled: { false }, read: { _ in
                try await Task.sleep(for: .seconds(30))
                return .auto
            }, write: { _, _, _, _ in XCTFail("Cancelled before write"); throw CancellationError() }))
        let started = ContinuousClock.now
        await engine.restoreUntilDeadline(epoch: 1, timeout: .milliseconds(20))
        XCTAssertLessThan(started.duration(to: .now), .seconds(2))
        XCTAssertTrue(try state.hasPendingRecovery())
        let native = Native(state); await native.seed(target, .auto)
        await worker(state, native).restoreUntilDeadline(epoch: 2)
        XCTAssertFalse(try state.hasPendingRecovery())
        let modes = await native.modes; XCTAssertEqual(modes[target], .yolo)
    }
}
