import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

@MainActor
final class AgentPresentationSessionTests: XCTestCase {
    private final class Fixture {
        var requests: [Data] = []
        var clock: TimeInterval = 0
        var defaults = 0
        var faults = 0
        var intercept: ((Data) async throws -> Data?)?
        var didFault: (() -> Void)?
        func response(_ request: Data) -> Data {
            let b = [UInt8](request)
            if b[2] == 0x9F { return Data([0xAA, 0xBB, 0x9F, 0] + Array(FirmwareCapabilityProfile.ws2CatalogKey.utf8) + [0xCC, 0xDD]) }
            if b[2] == 0x88 {
                if b[3] == 0 { return Data([0xAA, 0xBB, 0x88, 0, 0, 35, 0xCC, 0xDD]) }
                if b[3] == 2 { return Data([0xAA, 0xBB, 0x88, 0, 2, b[4], 0, 0, 0xCC, 0xDD]) }
                return Data([0xAA, 0xBB, 0x88, 0, 3, b[4]] + Array(repeating: 0, count: 10) + [0xCC, 0xDD])
            }
            return Data([0xAA, 0xBB, b[2], 0, 0xCC, 0xDD])
        }
        func session(catalogSnapshot: @escaping @MainActor () async -> FirmwareRuntimeCatalog.Snapshot = {
            await FirmwareRuntimeCatalog.shared.snapshot()
        }) -> AgentPresentationSession {
            AgentPresentationSession(exchange: { data in
                self.requests.append(data)
                if let result = try await self.intercept?(data) { return result }
                return self.response(data)
            }, sendSingleDefault: { self.defaults += 1; return true }, onFault: {
                self.faults += 1; self.didFault?()
            }, now: { self.clock }, catalogSnapshot: catalogSnapshot)
        }
    }
    private func task(_ id: String) -> WS3TaskMetadata { WS3TaskMetadata(client: .codex, session: id, event: "CodexPreToolUse")! }
    private let ack = Data([0xAA, 0xBB, 0x99, 0, 0xCC, 0xDD])

    func testForegroundContextIsBoundToConnectionAndPresentationLifetime() async throws {
        let io = Fixture(), session = io.session()
        XCTAssertNil(session.foregroundContext)
        session.updateConnection(connected: true, generation: 1)
        XCTAssertNil(session.foregroundContext)
        _ = try await session.activate(.multi)
        let first = try XCTUnwrap(session.foregroundContext)
        XCTAssertEqual(first.generation, 1)
        _ = try await session.activate(.multi)
        XCTAssertEqual(session.foregroundContext, first)
        _ = try await session.activate(.single)
        XCTAssertNil(session.foregroundContext)
        _ = try await session.activate(.multi)
        XCTAssertNotEqual(session.foregroundContext, first)
        session.updateConnection(connected: false, generation: 1)
        XCTAssertNil(session.foregroundContext)
        session.updateConnection(connected: true, generation: 2)
        XCTAssertNil(session.foregroundContext)
        _ = try await session.activate(.multi)
        XCTAssertEqual(session.foregroundContext?.generation, 2)
        XCTAssertNotEqual(session.foregroundContext, first)
        await session.quiesce()
        XCTAssertNil(session.foregroundContext)
    }

    func testOldProbeCannotMutateReconnectedMode() async throws {
        let io = Fixture(), session = io.session()
        session.updateConnection(connected: true, generation: 1)
        let started = expectation(description: "old probe entered")
        var release: CheckedContinuation<Data?, Error>?
        io.intercept = { data in
            if io.requests.count == 1 {
                started.fulfill()
                return try await withCheckedThrowingContinuation { release = $0 }
            }
            return nil
        }
        let old = Task { try await session.activate(.multi) }
        await fulfillment(of: [started], timeout: 2)
        session.updateConnection(connected: false, generation: 1)
        session.updateConnection(connected: true, generation: 2)
        XCTAssertNil(session.requestedMode)
        _ = try await session.activate(.single)
        release?.resume(returning: io.response(io.requests[0]))
        do { _ = try await old.value; XCTFail("old connection must fail") } catch {}
        XCTAssertEqual(session.requestedMode, .single)
        XCTAssertFalse(io.requests.contains(WS3PresentationCommand.setMode(.multi).request!))
    }

    func testKeyboardModeBoundaryDrainsOldWriteThenClearsInsteadOfReplaying() async throws {
        let io = Fixture(), session = io.session()
        session.updateConnection(connected: true, generation: 1)
        _ = try await session.activate(.multi)
        let submitted = expectation(description: "old write"), cleared = expectation(description: "clear after mode boundary")
        var release: CheckedContinuation<Data?, Error>?
        var snapshots: [WS3TaskSnapshot] = []
        io.intercept = { data in
            if let snapshot = WS3TaskSnapshot(request: data) {
                snapshots.append(snapshot)
                if snapshots.count == 1 {
                    submitted.fulfill()
                    return try await withCheckedThrowingContinuation { release = $0 }
                }
                cleared.fulfill()
            }
            return nil
        }
        session.observe(task("old"), state: 7)
        await fulfillment(of: [submitted], timeout: 2)
        session.keyboardWorkModeChanged()
        release?.resume(returning: ack)
        await fulfillment(of: [cleared], timeout: 2)
        XCTAssertTrue(snapshots[1].slots.allSatisfy { $0 == nil })
        XCTAssertTrue(session.overview().tasks.isEmpty)
        session.updateConnection(connected: false, generation: 1)
    }
}
