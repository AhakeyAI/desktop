import XCTest
@testable import AhaKeyConfigAgent

final class CursorHookHandlerTests: XCTestCase {
    func testAutomaticSwitchExplicitlyAllows() {
        XCTAssertEqual(CursorHookHandler.standardOutput(for: 0), #"{"permission":"allow"}"#)
    }
}
