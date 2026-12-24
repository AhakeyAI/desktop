import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class CodexHookApprovalTests: XCTestCase {
    func testNativePermissionRequestsOnlyGrantVerifiedAuto() throws {
        for verified in [false, true] {
            let hook = try XCTUnwrap(CodexHookApproval.permissionRequestOutput(verifiedAuto: verified)["hookSpecificOutput"] as? [String: Any])
            XCTAssertEqual(hook["hookEventName"] as? String, "PermissionRequest")
            XCTAssertEqual((hook["decision"] as? [String: String])?["behavior"], verified ? "allow" : nil)
        }
    }
    func testMissingConfigDropsOldLeaseBeforeUserRecreatesPolicy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("config.toml")
        try "approval_policy = \"on-request\"\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(CodexConfigLeverSync.apply(switchStateAuto: true, configURL: url), .replaced)
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(CodexConfigLeverSync.migrateLegacyPolicy(configURL: url), .missingConfig)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.appendingPathExtension("ahakey-auto-lease").path))
        try "approval_policy = \"never\"\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(CodexConfigLeverSync.migrateLegacyPolicy(configURL: url), .noLegacyPolicy)
    }
}
