import Foundation
import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

final class CursorStateRoutingTests: XCTestCase {
    func testMissingRealIdentityNeverInventsTaskOrApproval() throws {
        for event in ["beforeSubmitPrompt", "beforeReadFile"] {
            let request = try XCTUnwrap(HookClient.stateRequest(event: event, stdin: Data(#"{"file_path":"not-a-session"}"#.utf8)))
            XCTAssertEqual(request["cmd"] as? String, "state")
            XCTAssertNil(request["task"])
            XCTAssertNil(request["permission"])
        }
    }
}
