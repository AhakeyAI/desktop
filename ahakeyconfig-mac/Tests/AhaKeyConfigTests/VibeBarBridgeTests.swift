import XCTest
import AhaKeyConfigShared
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

    func testAgentWorkingStateFollowsHookLifecycleRatherThanTimestamp() {
        let running = LatestHookActivity(client: .kimi, host: .terminal, timestamp: 1, stateValue: 2)
        let waiting = LatestHookActivity(client: .kimi, host: .terminal, timestamp: 1, stateValue: 1)
        let completed = LatestHookActivity(client: .kimi, host: .terminal, timestamp: 100, stateValue: 5)
        let sessionEnded = LatestHookActivity(client: .kimi, host: .terminal, timestamp: 100, stateValue: 8)
        XCTAssertTrue(VibeBarBridge.agentIsWorking(activity: running))
        XCTAssertTrue(VibeBarBridge.agentIsWorking(activity: waiting))
        XCTAssertFalse(VibeBarBridge.agentIsWorking(activity: completed))
        XCTAssertFalse(VibeBarBridge.agentIsWorking(activity: sessionEnded))
        XCTAssertFalse(VibeBarBridge.agentIsWorking(activity: nil))
    }

    func testHookLightsFollowCurrentMultiTaskPresentation() throws {
        var registry = WS3TaskRegistry()
        let running = try XCTUnwrap(WS3TaskMetadata(client: .codex, session: "running", event: "CodexUserPromptSubmit"))
        let waiting = try XCTUnwrap(WS3TaskMetadata(client: .kimi, session: "waiting", event: "KimiPermissionRequest"))
        let done = try XCTUnwrap(WS3TaskMetadata(client: .claude, session: "done", event: "Stop"))
        registry.observe(running, state: 7, at: 100)
        registry.observe(waiting, state: 1, at: 100)
        registry.observe(done, state: 7, at: 100)
        registry.observe(done, state: 5, at: 101)
        let overview = registry.overview(connected: true, at: 101)
            .reportingPresentation(mode: .multi, busy: false)
        let mapped = VibeBarBridge.hookTaskStates(overview: overview)
        XCTAssertTrue(mapped.isMulti)
        XCTAssertEqual(mapped.states, [.running, .waiting, .done, nil])
        XCTAssertFalse(VibeBarBridge.hookTaskStates(overview: nil).isMulti)
        XCTAssertFalse(VibeBarBridge.hookTaskStates(overview: overview.reportingPresentation(mode: .single, busy: false)).isMulti)
    }

    func testLCDArtworkDefaultsToMode0ClaudeGifWhenUnset() {
        let resolved = VibeBarBridge.resolveLCDArtwork(
            mode: .mode3,
            syncedDraft: nil,
            confirmedWS3PNG: nil,
            fingerprint: { _ in nil },
            defaultAssetPath: { $0 == .mode0 ? "/bundle/claude_0.gif" : nil }
        )
        XCTAssertEqual(resolved, .path("/bundle/claude_0.gif", nil))
    }

    func testLCDArtworkUsesSyncedLocalPathAndDetectsSamePathOverwrite() {
        var synced = AhaKeyStudioDraft.default
        var mode1 = synced.draft(for: .mode1)
        mode1.oled.localAssetPath = "/Users/test/custom.gif"
        synced.updateMode(mode1)

        let fp1 = VibeBarBridge.FileFingerprint(mtimeSec: 100, mtimeNsec: 1, size: 1200, inode: 10)
        let fp2 = VibeBarBridge.FileFingerprint(mtimeSec: 101, mtimeNsec: 2, size: 1200, inode: 10)

        let first = VibeBarBridge.resolveLCDArtwork(
            mode: .mode1,
            syncedDraft: synced,
            confirmedWS3PNG: nil,
            fingerprint: { $0 == "/Users/test/custom.gif" ? fp1 : nil },
            defaultAssetPath: { _ in "/bundle/claude_0.gif" }
        )
        let overwritten = VibeBarBridge.resolveLCDArtwork(
            mode: .mode1,
            syncedDraft: synced,
            confirmedWS3PNG: nil,
            fingerprint: { $0 == "/Users/test/custom.gif" ? fp2 : nil },
            defaultAssetPath: { _ in "/bundle/claude_0.gif" }
        )
        XCTAssertEqual(first, .path("/Users/test/custom.gif", fp1))
        XCTAssertEqual(overwritten, .path("/Users/test/custom.gif", fp2))
        XCTAssertNotEqual(first, overwritten)
    }

    func testLCDArtworkPrefersConfirmedWS3PreviewPNGOverDefault() {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let resolved = VibeBarBridge.resolveLCDArtwork(
            mode: .mode1,
            syncedDraft: nil,
            confirmedWS3PNG: png,
            fingerprint: { _ in nil },
            defaultAssetPath: { _ in "/bundle/claude_0.gif" }
        )
        XCTAssertEqual(resolved, .imageData(png))
    }

    func testConfirmedWS3ArtworkStoreRequiresMatchingReadbackAndConfirmedWrite() throws {
        let store = StudioConfirmedLCDArtworkStore.shared
        store.resetForTesting()
        defer { store.resetForTesting() }

        let frame = Data(repeating: 0x5A, count: 25_600)
        let payload = try WS3ResourcePayload(entryID: 0, frames: [frame])
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let draft = StudioResourceInspectorModel.Draft(
            payload: payload,
            thumbnail: nil,
            previewPNG: png,
            filename: "custom.png",
            sourceFrameCount: 1,
            wasResized: false
        )

        let matchingReadback = try XCTUnwrap(WS3ResourceReadback(
            id: 0,
            basic: .resourceBasic(userValid: true, writeState: .valid),
            integrity: .resourceIntegrity(
                frames: payload.frameCount,
                bytes: UInt32(payload.bytes.count),
                crc32: payload.crc32
            )
        ))
        let mismatchedReadback = try XCTUnwrap(WS3ResourceReadback(
            id: 0,
            basic: .resourceBasic(userValid: true, writeState: .valid),
            integrity: .resourceIntegrity(
                frames: payload.frameCount,
                bytes: UInt32(payload.bytes.count),
                crc32: payload.crc32 ^ 1
            )
        ))
        let writingReadback = try XCTUnwrap(WS3ResourceReadback(
            id: 0,
            basic: .resourceBasic(userValid: false, writeState: .writing),
            integrity: .resourceIntegrity(frames: 0, bytes: 0, crc32: 0)
        ))

        // 1. Unconfirmed draft must NOT appear
        store.update(
            deviceID: "dev-1",
            display: WS3DisplaySnapshot(generation: 1, brightness: 80, resources: [matchingReadback]),
            drafts: [0: draft],
            unconfirmed: [0]
        )
        XCTAssertNil(store.confirmedArtwork(deviceID: "dev-1", mode: .mode0))

        // 2. Mismatched metadata must NOT appear
        store.update(
            deviceID: "dev-1",
            display: WS3DisplaySnapshot(generation: 1, brightness: 80, resources: [mismatchedReadback]),
            drafts: [0: draft],
            unconfirmed: []
        )
        XCTAssertNil(store.confirmedArtwork(deviceID: "dev-1", mode: .mode0))

        // 3. In-progress writing state must NOT appear
        store.update(
            deviceID: "dev-1",
            display: WS3DisplaySnapshot(generation: 1, brightness: 80, resources: [writingReadback]),
            drafts: [0: draft],
            unconfirmed: []
        )
        XCTAssertNil(store.confirmedArtwork(deviceID: "dev-1", mode: .mode0))

        // 4. Matching committed readback with confirmed write DOES appear — and only for that device
        store.update(
            deviceID: "dev-1",
            display: WS3DisplaySnapshot(generation: 1, brightness: 80, resources: [matchingReadback]),
            drafts: [0: draft],
            unconfirmed: []
        )
        XCTAssertEqual(store.confirmedArtwork(deviceID: "dev-1", mode: .mode0), png)
        XCTAssertNil(store.confirmedArtwork(deviceID: "dev-2", mode: .mode0))
        XCTAssertNil(store.confirmedArtwork(deviceID: nil, mode: .mode0))
    }
}
