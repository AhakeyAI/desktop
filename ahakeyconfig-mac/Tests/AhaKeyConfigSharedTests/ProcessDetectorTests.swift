import XCTest
@testable import AhaKeyConfigShared

final class ProcessDetectorTests: XCTestCase {
    func testDefaultTargetsContainSupportedIDEs() {
        let targets = ProcessDetector.defaultTargets()
        let names = Set(targets.map { $0.name })
        XCTAssertTrue(names.contains("Cursor"))
        XCTAssertTrue(names.contains("Visual Studio Code"))
        XCTAssertTrue(names.contains("Claude Code"))
        XCTAssertTrue(names.contains("Kimi Code"))
        XCTAssertTrue(names.contains("Codex"))
    }

    /// isAnyTargetRunning 翻转：发布一次。
    func testDecidePublishIsAnyTargetRunningFlipPublishes() {
        let cursor = ProcessDetector.Target(name: "Cursor", bundleIdentifier: "com.example.cursor")
        let running = ProcessDetector.DetectionSnapshot(runningTargets: [cursor], isAnyTargetRunning: true)
        let idle = ProcessDetector.DetectionSnapshot(runningTargets: [], isAnyTargetRunning: false)

        XCTAssertEqual(ProcessDetector.decidePublish(old: running, new: idle), idle)
        XCTAssertEqual(ProcessDetector.decidePublish(old: idle, new: running), running)
        // 稳态（持续空 / 持续同集合）不发布
        XCTAssertNil(ProcessDetector.decidePublish(old: idle, new: idle))
    }
}
