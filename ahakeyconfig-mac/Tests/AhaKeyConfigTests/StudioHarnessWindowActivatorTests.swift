import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

final class StudioHarnessWindowActivatorTests: XCTestCase {
    func testDesktopHostWinsOverClientFallback() {
        let activity = LatestHookActivity(client: .kimi, host: .codexDesktop, timestamp: 100)
        XCTAssertEqual(StudioHarnessWindowActivator.applicationNames(for: activity), ["Codex"])
    }

    func testTerminalUsesTerminalAndUnidentifiedHostUsesHarness() {
        let terminal = LatestHookActivity(client: .claude, host: .terminal, timestamp: 100)
        XCTAssertEqual(Array(StudioHarnessWindowActivator.applicationNames(for: terminal).prefix(3)),
            ["iTerm", "iTerm2", "Terminal"])

        let unidentified = LatestHookActivity(client: .kimi, host: .unidentified, timestamp: 100)
        XCTAssertEqual(Array(StudioHarnessWindowActivator.applicationNames(for: unidentified).prefix(2)),
            ["Kimi Code", "Kimi"])
    }
}
