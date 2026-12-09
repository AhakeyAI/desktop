import XCTest
@testable import AhaKeyConfig

@MainActor
final class VibeBarBridgeTests: XCTestCase {
    func testAgentBatteryWinsWhileCoreHasNoProtocolReadback() {
        XCTAssertEqual(VibeBarBridge.batteryLevel(coreBattery: 0, coreConnected: true,
            coreHasProtocolReadback: false, agentBattery: 29, agentConnected: true), 29)
    }

    func testMissingBatteryIsNotPresentedAsZero() {
        XCTAssertNil(VibeBarBridge.batteryLevel(coreBattery: 0, coreConnected: true,
            coreHasProtocolReadback: false, agentBattery: nil, agentConnected: false))
    }

    func testActualZeroBatteryRemainsValid() {
        XCTAssertEqual(VibeBarBridge.batteryLevel(coreBattery: 0, coreConnected: true,
            coreHasProtocolReadback: true, agentBattery: nil, agentConnected: false), 0)
    }

    func testLCDArtworkDefaultsToMode0ClaudeGifWhenUnset() {
        let draft = AhaKeyStudioDraft.default
        let resolved = VibeBarBridge.resolveLCDArtwork(
            mode: .mode3,
            draft: draft,
            resourceSnapshot: nil,
            fileExists: { _ in false },
            defaultAssetPath: { $0 == .mode0 ? "/bundle/claude_0.gif" : nil }
        )
        XCTAssertEqual(resolved, .path("/bundle/claude_0.gif"))
    }

    func testLCDArtworkUsesModeSpecificCustomLocalPathWhenPresent() {
        var draft = AhaKeyStudioDraft.default
        var mode1 = draft.draft(for: .mode1)
        mode1.oled.localAssetPath = "/Users/test/custom.gif"
        draft.updateMode(mode1)

        let resolved = VibeBarBridge.resolveLCDArtwork(
            mode: .mode1,
            draft: draft,
            resourceSnapshot: nil,
            fileExists: { $0 == "/Users/test/custom.gif" },
            defaultAssetPath: { $0 == .mode0 ? "/bundle/claude_0.gif" : "/bundle/cursor.gif" }
        )
        XCTAssertEqual(resolved, .path("/Users/test/custom.gif"))
    }

    func testLCDArtworkPrefersWS3ResourcePreviewPNGOverDefault() {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let snapshot = StudioResourceDraftStore.Snapshot(
            items: [
                .init(entry: 5, bytes: Data(), checksum: 0, frameCount: 1,
                      previewPNG: png, filename: "custom.png", sourceFrameCount: 1, wasResized: false)
            ]
        )
        let resolved = VibeBarBridge.resolveLCDArtwork(
            mode: .mode1,
            draft: .default,
            resourceSnapshot: snapshot,
            fileExists: { _ in false },
            defaultAssetPath: { _ in "/bundle/claude_0.gif" }
        )
        XCTAssertEqual(resolved, .imageData(png))
    }

    func testLCDArtworkSkipsRestoredDefaultWS3Entry() {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let snapshot = StudioResourceDraftStore.Snapshot(
            items: [
                .init(entry: 0, bytes: Data(), checksum: 0, frameCount: 1,
                      previewPNG: png, filename: "old.png", sourceFrameCount: 1, wasResized: false)
            ],
            defaults: [0]
        )
        let resolved = VibeBarBridge.resolveLCDArtwork(
            mode: .mode0,
            draft: .default,
            resourceSnapshot: snapshot,
            fileExists: { _ in false },
            defaultAssetPath: { _ in "/bundle/claude_0.gif" }
        )
        XCTAssertEqual(resolved, .path("/bundle/claude_0.gif"))
    }
}
