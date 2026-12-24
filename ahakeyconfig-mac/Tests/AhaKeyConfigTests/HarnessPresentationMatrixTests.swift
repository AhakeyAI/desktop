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
