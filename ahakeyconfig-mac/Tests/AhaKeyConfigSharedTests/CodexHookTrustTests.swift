import XCTest
@testable import AhaKeyConfigShared

final class CodexHookTrustTests: XCTestCase {
    /// 与本机 codex 0.144.1 实跑验证过的向量：写入该 trusted_hash 后，
    /// `codex exec`（不带 --dangerously-bypass-hook-trust）会真正执行 SessionStart hook。
    func testTrustedHashMatchesCodexComputedValue() {
        let command = "/bin/zsh -lc ''\\''/Applications/AhaKey Studio.app/Contents/MacOS/ahakeyconfig-agent'\\'' hook CodexSessionStart'"
        let hash = CodexHookTrust.trustedHash(event: "SessionStart", matcher: "", command: command, timeout: 10)
        XCTAssertEqual(hash, "sha256:f2e49c181cca8d8ffd944c181e7be66aead8c4b2f654c4cba522e673d42e1dd4")
    }
}
