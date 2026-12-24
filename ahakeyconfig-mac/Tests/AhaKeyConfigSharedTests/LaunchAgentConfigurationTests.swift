import XCTest
@testable import AhaKeyConfigShared

final class LaunchAgentConfigurationTests: XCTestCase {
    func testCapturedSystemDisabledOverrideMatchesOnlyOurExactLabel() {
        let output = #"""
            disabled services = {
                "labs.aha.ahakeyconfig.agent.hil" => enabled
                "labs.aha.ahakeyconfig.agent" => disabled
                "other.background.service" => disabled
            }
            """#
        XCTAssertEqual(LaunchAgentConfiguration.systemDisabledOverride(in: output,
            commandSucceeded: true, label: "labs.aha.ahakeyconfig.agent"), true)
        XCTAssertEqual(LaunchAgentConfiguration.systemDisabledOverride(in: output,
            commandSucceeded: true, label: "labs.aha.ahakeyconfig.agent.hil"), false)
        XCTAssertNil(LaunchAgentConfiguration.systemDisabledOverride(in: output,
            commandSucceeded: true, label: "labs.aha.ahakeyconfig"))
        XCTAssertNil(LaunchAgentConfiguration.systemDisabledOverride(in: output,
            commandSucceeded: false, label: "labs.aha.ahakeyconfig.agent"))
    }

    func testSameBinaryWithOldSocketMustBeMigratedBeforeStarting() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let binary = "/Applications/AhaKey Studio.app/Contents/MacOS/ahakeyconfig-agent"
        let expected = [binary, "--socket", "/tmp/ahakey.sock"]
        let previous = [binary, "--socket", "/Users/test/Library/Application Support/AhaKeyConfig/ahakey.sock"]
        let data = try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": previous], format: .xml, options: 0)
        try data.write(to: url)
        XCTAssertTrue(LaunchAgentConfiguration.needsRewrite(plistURL: url, expectedArguments: expected))
        let migrated = try PropertyListSerialization.data(fromPropertyList: ["ProgramArguments": expected], format: .xml, options: 0)
        try migrated.write(to: url)
        XCTAssertFalse(LaunchAgentConfiguration.needsRewrite(plistURL: url, expectedArguments: expected))
    }
}
