import Foundation
import XCTest
@testable import AhaKeyConfigShared

@MainActor
final class ApprovalRevocationFeedbackTests: XCTestCase {
    private struct Fixture {
        let root: URL
        let state: CodexDesktopLeverState
        let lease: CodexDesktopLeverState.Lease
        var config: URL { root.appendingPathComponent("isolated-codex.toml") }
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            state = CodexDesktopLeverState(directory: root)
            try state.setManagementEnabled(true)
            let owner = CodexDesktopSessionBridge.Owner(threadID: UUID().uuidString, clientID: UUID().uuidString)
            let baseline = try CodexDesktopSessionBridge.Settings(encoded: JSONSerialization.data(withJSONObject:
                ["approvalPolicy": "on-request", "permissions": ":workspace"]))
            let desired = try CodexDesktopSessionBridge.Settings(encoded: JSONSerialization.data(withJSONObject:
                ["approvalPolicy": "never", "permissions": ":danger-full-access"]))
            lease = try state.prepare(owner: owner, baseline: baseline, intended: desired)
        }
        func begin() -> ApprovalAutomationControl.RevocationOutcome {
            ApprovalAutomationControl.beginRevocation(.codex, directory: root, codexURL: config)
        }
        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    func testGenuineConfigFailureCannotBeHiddenByPendingNativeRecovery() async throws {
        let f = try Fixture(); defer { f.remove() }
        try FileManager.default.createDirectory(at: f.config, withIntermediateDirectories: false)
        try Data([1]).write(to: f.config.appendingPathExtension("ahakey-auto-lease"))
        let initial = f.begin()
        XCTAssertEqual(initial, .failed)
        let result = await ApprovalRevocationFeedback.wait(initial, directory: f.root,
            isCurrent: { true }, pause: { XCTFail("A real cleanup error must not be deferred"); throw CancellationError() })
        XCTAssertEqual(result, .notConfirmed)
    }
    func testClientSpecificKimiRecoveryDoesNotWaitOnActiveCodexLeases() async throws {
        let f = try Fixture(); defer { f.remove() }
        let kimi = KimiDesktopLeverState(directory: f.root)
        let target = try KimiDesktopLeverState.Target(home: "/tmp/kimi-fixture", sessionID: "session")
        try kimi.authorize(target, title: "Fixture")
        let lease = try kimi.prepare(target, baseline: .yolo, intended: .auto)
        let initial = ApprovalAutomationControl.beginRevocation(.kimi, directory: f.root,
            kimiURL: f.root.appendingPathComponent("kimi.toml"))
        XCTAssertEqual(initial, .recovering)
        let result = await ApprovalRevocationFeedback.wait(initial, directory: f.root, client: .kimi,
            isCurrent: { true }, pause: { XCTAssertTrue(try kimi.removeAfterVerifiedRestore(lease)) })
        XCTAssertEqual(result, .confirmed)
        XCTAssertEqual(try f.state.snapshot().leases.count, 1)
    }
}
