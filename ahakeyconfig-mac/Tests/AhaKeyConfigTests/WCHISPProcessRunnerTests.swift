import Foundation
import XCTest
@testable import AhaKeyConfig

final class WCHISPProcessRunnerTests: XCTestCase {
    func testDrainsLargeUTF8OutputAndStderrBeforeReturningFailureStatus() async throws {
        let runner = WCHISPProcessRunner()
        let line = "键盘😀诊断输出\n"
        let result = try await runner.run(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c",
            "printf 'BEGIN\\n'; i=0; while [ \"$i\" -lt 8192 ]; do printf '键盘😀诊断输出\\n'; i=$((i+1)); done; printf 'END\\n' >&2; exit 9"])
        XCTAssertEqual(result.status, 9)
        XCTAssertEqual(result.output, "BEGIN\n" + String(repeating: line, count: 8192) + "END\n")
    }
}
