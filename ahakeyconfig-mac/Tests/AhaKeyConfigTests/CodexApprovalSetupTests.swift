import XCTest
@testable import AhaKeyConfig

@MainActor
final class CodexApprovalSetupTests: XCTestCase {
    func testOfferAndDeclineNeverWritePolicyAndDoNotRepeatOnEveryAutoTransition() {
        var choice = CodexApprovalSetupModel.Choice.undecided
        var writes = 0
        let model = CodexApprovalSetupModel(readChoice: { choice }, saveChoice: { choice = $0 }, configure: { writes += 1; return true })
        XCTAssertTrue(model.offer())
        XCTAssertFalse(model.offer())
        XCTAssertEqual(writes, 0)
        _ = model.resolve(manageSessions: false)
        XCTAssertEqual(choice, .keepCurrent)
        XCTAssertEqual(writes, 0)
        XCTAssertFalse(model.offer())
        XCTAssertTrue(model.offer(force: true), "User can reopen setup after declining")
        _ = model.resolve(manageSessions: false)
        XCTAssertEqual(writes, 0)
    }
}
