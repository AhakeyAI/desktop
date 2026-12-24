import XCTest
import AhaKeyConfigShared
@testable import AhaKeyConfig

@MainActor
final class StudioScreenArtworkPlanTests: XCTestCase {
    private func payload(_ entry: UInt8, count: Int) throws -> WS3ResourcePayload {
        try .init(entryID: entry, frames: (0..<count).map { Data(repeating: UInt8($0), count: 25_600) })
    }
    func testOldIdleDraftIsRetainedButNotSubmittedUntilExplicitCompletedWrite() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("resources.plist")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let old = try payload(8, count: 1), completed = try payload(11, count: 12)
        let store = StudioResourceDraftStore(url: url)
        let items = [old, completed].map { p in StudioResourceDraftStore.Item(entry: p.entryID, bytes: p.bytes, checksum: p.crc32,
            frameCount: p.frameCount, previewPNG: nil, filename: "test.gif", sourceFrameCount: Int(p.frameCount), wasResized: false) }
        try await store.save(.init(items: items), revision: 1)
        let model = StudioResourceInspectorModel(storeURL: url)
        for _ in 0..<1000 {
            if !model.isPreparing { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertEqual(model.drafts[8]?.payload, old)
        XCTAssertFalse(model.screenDirtyEntries.contains(8))
        model.selectEntry(11)
        try model.stageCompletedFallback(mode: .mode2)
        XCTAssertEqual(model.drafts[8]?.payload, try StudioScreenArtworkPlan.fallback(completed))
        XCTAssertTrue(model.screenDirtyEntries.contains(8))
        XCTAssertEqual(model.drafts[11]?.payload, completed)
    }

    func testPendingIdleRestoreSurvivesRelaunchAfterCompletedRestoreSucceeded() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("resources.plist")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = StudioResourceDraftStore(url: url)
        try await store.save(.init(defaults: [8], completedFallbacks: [8]), revision: 1)
        let model = StudioResourceInspectorModel(storeURL: url)
        for _ in 0..<1000 {
            if !model.isPreparing { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertTrue(model.screenDirtyEntries.contains(8))
        XCTAssertEqual(StudioScreenArtworkPlan.pending(mode: 2, presentation: .single, dirty: model.screenDirtyEntries), [8])
        model.selectEntry(11); model.discardSelection()
        XCTAssertFalse(model.defaultDrafts.contains(8))
        XCTAssertFalse(model.completedFallbacks.contains(8))
    }
}
