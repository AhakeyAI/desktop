import XCTest
@testable import AhaKeyConfigShared

final class CodexCLIPathResolverTests: XCTestCase {
    func testSkipsBrokenLocalSymlinkAndFindsBundledChatGPTCLI() {
        let installed = CodexCLIPathResolver.installedCLI(path: "/usr/bin:/bin", homeDirectory: "/Users/test") { _ in false }
        let bundled = CodexCLIPathResolver.bundledCLI(homeDirectory: "/Users/test") {
            $0 == "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        }
        XCTAssertNil(installed)
        XCTAssertEqual(bundled, "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
    }
}
