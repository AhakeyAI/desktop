import XCTest
@testable import AhaKeyConfig
@testable import AhaKeyConfigShared

@MainActor
final class StudioKimiPermissionsModelTests: XCTestCase {
    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let candidate: StudioKimiPermissionsModel.Candidate
        var state: KimiDesktopLeverState { .init(directory: root) }
        init() throws {
            candidate = .init(target: try .init(home: "/tmp/kimi-home", sessionID: "session-A"), title: "A",
                serverID: "01" + String(repeating: "A", count: 24))
        }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }
    private actor Counter {
        var notifications = 0
        func notify() -> Bool { notifications += 1; return true }
    }
    func testConfirmedAuthorizationPersistsOnlySelectedTargetAndDefersNativeWriteToAgent() async throws {
        let f = try Fixture(); defer { f.remove() }
        let candidate = f.candidate, counter = Counter()
        let model = StudioKimiPermissionsModel(state: f.state, access: .init(
            inspect: { .init(sessions: [candidate], limited: false) }, verify: { $0 == candidate }, notify: { await counter.notify() }))
        await model.inspect(); await model.authorize(candidate)
        XCTAssertEqual(try f.state.snapshot().grants.map(\.target), [candidate.target])
        XCTAssertEqual(try f.state.snapshot().grants.first?.preferredServerID, candidate.serverID)
        XCTAssertTrue(try f.state.snapshot().leases.isEmpty)
        let notifications = await counter.notifications; XCTAssertEqual(notifications, 1)
    }
}
