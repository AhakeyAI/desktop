import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class HarnessPresentationMatrixTests: XCTestCase {
    func testEveryHarnessHasDisplayNameAndWindowTarget() {
        for client in WS3TaskClient.allCases {
            let activity = LatestHookActivity(client: client, host: .unidentified, timestamp: 100)
            XCTAssertEqual(activity.presentationClient, client)
            XCTAssertFalse(client.displayName.isEmpty)
            XCTAssertFalse(StudioHarnessWindowActivator.applicationNames(for: activity).isEmpty,
                "Missing window target for \(client.rawValue)")
        }
    }

    func testIntegratedHostUsesHostIconAndWindow() {
        let expectations: [(HookExecutionHost, WS3TaskClient, String)] = [
            (.orca, .orca, "Orca"),
            (.t3Code, .t3Code, "T3 Code"),
            (.lobeHub, .lobeHub, "LobeHub"),
        ]
        for (host, client, appName) in expectations {
            let activity = LatestHookActivity(client: .codex, host: host, timestamp: 100)
            XCTAssertEqual(activity.presentationClient, client)
            XCTAssertEqual(client.displayName, appName)
            XCTAssertEqual(StudioHarnessWindowActivator.applicationNames(for: activity).first, appName)
        }
    }

    func testCursorIsPresentedAsGrokBuild() {
        XCTAssertEqual(StudioHookClient.cursor.name, "GrokBuild")
        XCTAssertEqual(WS3TaskClient.cursor.displayName, "GrokBuild")
        XCTAssertEqual(AhaKeyModeSlot.mode1.defaultName, "GrokBuild")
        XCTAssertEqual(StudioHarnessWindowActivator.clientApplicationNames(for: .cursor).first, "Grok Build")
    }

    func testLegacyCursorModeNameMigratesToGrokBuild() {
        let scope = StudioDeviceScope(UUID().uuidString)
        defer { UserDefaults.standard.removeObject(forKey: scope.key("ahakey.mode.customNames.v1")) }
        AhaKeyModeNameStore.save([0: "Custom Claude", 1: "Cursor"], scope: scope)

        let names = AhaKeyModeNameStore.load(scope: scope)
        XCTAssertEqual(names[0], "Custom Claude")
        XCTAssertEqual(names[1], "GrokBuild")
    }

    @MainActor
    func testIntegratedHostsNeverScheduleDuplicateCoreHookInstallation() {
        let schedule = AgentManager.hookInstallationSchedule(StudioHookClient.allCases)
        for client in StudioHookClient.allCases {
            XCTAssertEqual(schedule.filter { $0 == client }.count, 1, client.rawValue)
        }
        let hostOnly = AgentManager.hookInstallationSchedule([.orca])
        XCTAssertEqual(hostOnly, [.orca, .claude, .cursor, .codex, .kimi])
    }
}
