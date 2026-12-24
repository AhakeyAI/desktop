import XCTest
@testable import AhaKeyConfigShared

final class OpenCodeStatusHooksTests: XCTestCase {
    func testKeepsOtherPluginsAndRefusesAnExistingSameNameFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let config = home.appendingPathComponent("config directory")
        let adapter = try makeAdapter(home: home, config: config)
        let plugin = adapter.configurationURL
        XCTAssertEqual(plugin.path, config.appendingPathComponent("opencode/plugins/ahakey-studio.js").path)
        try adapter.update(install: true)
        XCTAssertTrue(adapter.isConfigured())
        let expected = try Data(contentsOf: plugin)
        let other = plugin.deletingLastPathComponent().appendingPathComponent("my-plugin.js")
        try Data("user".utf8).write(to: other)
        try adapter.update(install: true)
        XCTAssertEqual(try Data(contentsOf: plugin), expected)
        try adapter.update(install: false)
        XCTAssertFalse(adapter.isConfigured())
        XCTAssertEqual(try Data(contentsOf: other), Data("user".utf8))
        try Data("other owner".utf8).write(to: plugin)
        XCTAssertThrowsError(try adapter.update(install: true))
        XCTAssertThrowsError(try adapter.update(install: false))
        XCTAssertEqual(try Data(contentsOf: plugin), Data("other owner".utf8))
    }

    func testTracksOnlyKnownStatusesAndAValidSession() throws {
        for (status, expected) in [("busy", 7), ("retry", 7), ("idle", 5), ("deleted", 8)] {
            let data = try JSONSerialization.data(withJSONObject: ["status": status, "session_id": "ses_1", "prompt": "ignored"])
            let request = try XCTUnwrap(OpenCodeStatusHooks.stateRequest(from: data))
            XCTAssertEqual(request["cmd"] as? String, "state")
            XCTAssertEqual(request["value"] as? Int, expected)
            XCTAssertEqual(request["task"] as? [String: String],
                           ["client": "openCode", "session": "ses_1", "event": "OpenCodeStatus"])
            XCTAssertEqual(request.count, 3)
        }
        XCTAssertNil(OpenCodeStatusHooks.stateRequest(from: Data(#"{"status":"other","session_id":"ses_1"}"#.utf8)))
        XCTAssertNil(OpenCodeStatusHooks.stateRequest(from: Data(#"{"status":"busy","session_id":""}"#.utf8)))
    }

    func testV2DefinitionRegistersEventSubscriptionAndDependency() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let adapter = try makeAdapter(home: home, config: home.appendingPathComponent("config"))
        try adapter.update(install: true)
        let text = try XCTUnwrap(String(data: Data(contentsOf: adapter.configurationURL), encoding: .utf8))
        XCTAssertTrue(text.contains(#"import { Plugin } from "@opencode/plugin""#))
        XCTAssertTrue(text.contains("export default Plugin.define"))
        XCTAssertTrue(text.contains(#"id: "ahakey-studio""#))
        XCTAssertTrue(text.contains("ctx.event.subscribe({ signal: controller.signal })"))
        XCTAssertTrue(text.contains("return () => controller.abort()"))
        XCTAssertFalse(text.contains("export const AhaKeyStudio"))
        let packageURL = adapter.configurationURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("package.json")
        let package = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: packageURL)) as? [String: Any])
        XCTAssertEqual((package["dependencies"] as? [String: String])?["@opencode/plugin"], "^2.0.0")
        XCTAssertTrue(adapter.isConfigured())
    }

    func testLegacyV1PluginIsMigratedInsteadOfRejectedAsConflict() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let adapter = try makeAdapter(home: home, config: home.appendingPathComponent("config"))
        try FileManager.default.createDirectory(at: adapter.configurationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("export const AhaKeyStudio = async () => ({ event: async () => {} });".utf8)
            .write(to: adapter.configurationURL)
        try adapter.update(install: true)
        let text = try XCTUnwrap(String(data: Data(contentsOf: adapter.configurationURL), encoding: .utf8))
        XCTAssertTrue(text.contains("export default Plugin.define"))
        XCTAssertTrue(adapter.isConfigured())
    }

    func testExistingV2PluginWithDifferentContentIsUpdatedWithoutConflict() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let adapter = try makeAdapter(home: home, config: home.appendingPathComponent("config"))
        try FileManager.default.createDirectory(at: adapter.configurationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let old = """
            import { Plugin } from "@opencode/plugin";
            export default Plugin.define({ id: "ahakey-studio", setup() {} });
            """
        try Data(old.utf8).write(to: adapter.configurationURL)
        try adapter.update(install: true)
        let text = try XCTUnwrap(String(data: Data(contentsOf: adapter.configurationURL), encoding: .utf8))
        XCTAssertTrue(text.contains("ctx.event.subscribe"))
        XCTAssertTrue(adapter.isConfigured())
    }

    private func makeAdapter(home: URL, config: URL) throws -> OpenCodeStatusHooks {
        try OpenCodeStatusHooks(home: home, configHome: config.path, entryPath: "/a b/ahakey-hook",
            dependencyInstaller: { directory in
                let dependency = directory.appendingPathComponent("node_modules/@opencode/plugin/package.json")
                try FileManager.default.createDirectory(at: dependency.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("{}".utf8).write(to: dependency)
            })
    }
}
