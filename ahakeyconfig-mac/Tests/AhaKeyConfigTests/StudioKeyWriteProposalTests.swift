import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class StudioKeyWriteProposalTests: XCTestCase {
    func testReceiptOnlyClearsExactCurrentKeyAndPreservesOtherPendingWork() throws {
        let baseline = AhaKeyStudioDraft.default
        var pending = baseline
        var mode = pending.draft(for: .mode2)
        var key = mode.key(for: .submit); key.description = "UI-SAVE"; mode.updateKey(key)
        var peer = mode.key(for: .reject); peer.description = "Pending peer"; mode.updateKey(peer)
        pending.updateMode(mode)
        let actual = try StudioKeyWriteProposal.make(key: key, mode: .mode2)
        let reconciled = StudioKeyWriteProposal.reconcile(baseline: baseline, current: pending, actual: actual)
        XCTAssertEqual(reconciled.draft(for: .mode2).key(for: .submit), key)
        XCTAssertEqual(reconciled.draft(for: .mode2).key(for: .reject), baseline.draft(for: .mode2).key(for: .reject))
        XCTAssertNotEqual(reconciled.draft(for: .mode2).key(for: .reject), peer)
        XCTAssertEqual(reconciled.draft(for: .mode0), baseline.draft(for: .mode0))
        XCTAssertEqual(reconciled.draft(for: .mode2).oled, baseline.draft(for: .mode2).oled)
        key.description = "Different"
        XCTAssertEqual(StudioKeyWriteProposal.reconcile(baseline: baseline, current: pending, actual: try StudioKeyWriteProposal.make(key: key, mode: .mode2)), baseline)
    }
}
