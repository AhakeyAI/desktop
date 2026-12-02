import XCTest
@testable import AhaKeyConfig

final class PermissionRecheckStatusTests: XCTestCase {
    @MainActor
    func testCheckingFeedbackWaitsForResultAndAllowsRetryWithoutDuplicateRequests() async {
        let status = PermissionRecheckStatus()
        var pending: CheckedContinuation<Bool, Never>?
        let first = Task { await status.run { await withCheckedContinuation { pending = $0 } } }
        while pending == nil { await Task.yield() }
        XCTAssertTrue(status.isChecking)
        XCTAssertEqual(status.title, "正在检查…")
        var duplicates = 0
        await status.run { duplicates += 1; return false }
        XCTAssertEqual(duplicates, 0)
        pending?.resume(returning: true)
        await first.value
        XCTAssertEqual(status.state, .completed)
        XCTAssertFalse(status.isChecking)
        await status.run { false }
        XCTAssertEqual(status.state, .failed)
        await status.run { true }
        XCTAssertEqual(status.state, .completed)
    }
}
