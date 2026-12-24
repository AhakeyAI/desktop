import Foundation
import XCTest
@testable import AhaKeyConfigShared

final class KimiNativeCompatibilityTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    func testDiscoveryHonorsRelocationManagedLegacyAndActualNativeExecutable() throws {
        let home = try directory(), custom = home.appendingPathComponent("custom home")
        let explicit = KimiConfigPolicySync.location(home: home, environment: ["KIMI_CODE_HOME": custom.path], executables: [])
        XCTAssertEqual(explicit.layout, .nativeV2)
        XCTAssertEqual(explicit.configURL, custom.appendingPathComponent("config.toml"))
        let legacy = KimiConfigPolicySync.location(home: home,
            environment: ["KIMI_CODE_HOME": custom.path, "AHAKEY_KIMI_LAYOUT": "legacy"], executables: [])
        XCTAssertEqual(legacy.configURL, home.appendingPathComponent(".kimi/config.toml"))
        let executable = home.appendingPathComponent("kimi")
        try Data([0xCF, 0xFA, 0xED, 0xFE]).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        XCTAssertEqual(KimiConfigPolicySync.location(home: home, environment: [:], executables: [executable]).layout, .nativeV2)
        try Data("#!/usr/bin/python3\n".utf8).write(to: executable)
        XCTAssertEqual(KimiConfigPolicySync.location(home: home, environment: [:], executables: [executable]).layout, .legacyPython)
    }
    func testNativeOwnershipRevokesOnlyOurYoloAndPreservesUserNeverAskChange() throws {
        let root = try directory(), config = root.appendingPathComponent("config.toml"), control = root.appendingPathComponent("control")
        try "default_permission_mode = 'manual' # keep\r\n[other]\nvalue = 9\n".write(to: config, atomically: true, encoding: .utf8)
        XCTAssertEqual(KimiConfigPolicySync.apply(auto: true, configURL: config, controlDirectory: control, layout: .nativeV2), .updated)
        XCTAssertEqual(KimiConfigPolicySync.releaseOwnedAutomation(configURL: config), .updated)
        XCTAssertTrue(try String(contentsOf: config).contains("default_permission_mode = \"manual\" # keep\r\n"))
        _ = KimiConfigPolicySync.apply(auto: true, configURL: config, controlDirectory: control, layout: .nativeV2)
        try "default_permission_mode = \"auto\"\n".write(to: config, atomically: true, encoding: .utf8)
        XCTAssertEqual(KimiConfigPolicySync.releaseOwnedAutomation(configURL: config), .notOwned)
        XCTAssertEqual(try String(contentsOf: config), "default_permission_mode = \"auto\"\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: KimiConfigPolicySync.leaseURL(config).path))
    }
    func testHookReinstallRemovalPreserveFollowingProvidersAndUserHook() throws {
        let root = try directory(), location = KimiConfigPolicySync.location(home: root, environment: ["KIMI_CODE_HOME": root.path], executables: [])
        let input = "[[hooks]]\nevent = \"Stop\"\ncommand = \"/tmp/ahakeyconfig-agent hook KimiStop\"\n[providers.user]\napi_key = \"fixture-only\"\n[[hooks]]\nevent = \"Stop\"\ncommand = \"echo user\"\n"
        let first = try KimiHooksConfiguration.installing(in: input, location: location, agentPath: "/tmp/test agent's/ahakeyconfig-agent")
        XCTAssertTrue(first.contains("[providers.user]\napi_key = \"fixture-only\""))
        XCTAssertTrue(first.contains("command = \"echo user\""))
        XCTAssertTrue(first.contains("event = \"PermissionRequest\""))
        XCTAssertTrue(first.contains("event = \"PermissionResult\""))
        XCTAssertTrue(first.contains("AHAKEY_KIMI_APPROVAL_OBSERVATIONS=1"))
        XCTAssertEqual(try KimiHooksConfiguration.installing(in: first, location: location,
            agentPath: "/tmp/test agent's/ahakeyconfig-agent"), first)
        let removed = try KimiHooksConfiguration.removing(in: first)
        XCTAssertFalse(removed.contains("hook Kimi")); XCTAssertTrue(removed.contains("api_key = \"fixture-only\""))
        XCTAssertTrue(removed.contains("command = \"echo user\""))
    }
    func testCorruptOwnershipRegistryPreventsNewAutomaticGrant() throws {
        let root = try directory(), config = root.appendingPathComponent("config.toml"), control = root.appendingPathComponent("control")
        try FileManager.default.createDirectory(at: control, withIntermediateDirectories: true)
        try "not JSON".write(to: control.appendingPathComponent("kimi-owned-configs.json"), atomically: true, encoding: .utf8)
        let input = "default_permission_mode = \"manual\"\n"
        try input.write(to: config, atomically: true, encoding: .utf8)
        XCTAssertEqual(KimiConfigPolicySync.apply(auto: true, configURL: config, controlDirectory: control, layout: .nativeV2), .writeFailed)
        XCTAssertEqual(try String(contentsOf: config), input)
    }
}
