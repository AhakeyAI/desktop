import AppKit
import Combine
import AhaKeyConfigShared

@MainActor
final class StudioResourceInspectorModel: ObservableObject {
    struct Draft {
        let payload: WS3ResourcePayload
        let thumbnail: NSImage?
        let previewPNG: Data?
        let filename: String
        let sourceFrameCount: Int
        let wasResized: Bool
        var adaptationSummary: String? {
            if sourceFrameCount > Int(payload.frameCount) {
                return String(format: NSLocalizedString("已自动抽帧：%d→%d 帧，时长可能缩短", comment: ""), sourceFrameCount, Int(payload.frameCount))
            }
            return wasResized ? NSLocalizedString("已自动适配键盘屏幕", comment: "") : nil
        }
    }
    struct Conflict: Identifiable {
        let id = UUID()
        let entry: UInt8
        let deviceID: String
        let snapshot: WS3DisplaySnapshot
        let restoring: Bool
    }
    enum Failure: Error, LocalizedError {
        case missingReadback
        var errorDescription: String? {
            switch self {
            case .missingReadback: return NSLocalizedString("请先读取当前素材位置。", comment: "")
            }
        }
    }
    @Published var entry: UInt8 = 0
    @Published private(set) var drafts: [UInt8: Draft] = [:] { didSet { persistDrafts(); syncConfirmedArtworkStore() } }
    @Published private(set) var defaultDrafts: Set<UInt8> = [] { didSet { persistDrafts() } }
    @Published private(set) var completedFallbacks: Set<UInt8> = [] { didSet { persistDrafts() } }
    @Published private(set) var display: WS3DisplaySnapshot? { didSet { syncConfirmedArtworkStore() } }
    @Published private(set) var deviceID: String? { didSet { syncConfirmedArtworkStore() } }
    @Published private(set) var isBusy = false
    @Published private(set) var isReading = false
    @Published private(set) var isPreparing = false
    @Published private var unconfirmedByDevice: [String: Set<UInt8>] = [:] { didSet { persistDrafts(); syncConfirmedArtworkStore() } }
    var unconfirmed: Set<UInt8> { deviceID.flatMap { unconfirmedByDevice[$0] } ?? [] }
    var hasPendingOnOtherKeyboard: Bool {
        guard let deviceID else { return false }
        return unconfirmedByDevice.keys.contains { $0 != deviceID }
    }
    @Published var message: String?
    @Published var confirmsUpload = false
    @Published var confirmsRestore = false
    @Published var conflict: Conflict?
    let writeCompleted = PassthroughSubject<KeyboardWriteOutcome, Never>()
    private var operation: Task<Void, Never>?
    private var operationID: UUID?
    private var preparation: Task<Void, Never>?
    private let draftStore: StudioResourceDraftStore?
    private var isLoadingDrafts = false
    private var storageRevision: UInt64 = 0
    private var persistenceTask: Task<Void, Error>?

    init(storeURL: URL? = nil) {
        draftStore = storeURL.map { StudioResourceDraftStore(url: $0) }
        guard let store = draftStore else { return }
        isPreparing = true; isLoadingDrafts = true
        Task { @MainActor in
            defer { isLoadingDrafts = false; isPreparing = false }
            do {
                let loaded = try await store.load()
                drafts = Dictionary(uniqueKeysWithValues: loaded.snapshot.items.compactMap { item in
                    guard let payload = loaded.payloads[item.entry] else { return nil }
                    return (item.entry, Draft(payload: payload, thumbnail: item.previewPNG.flatMap(NSImage.init(data:)),
                        previewPNG: item.previewPNG, filename: item.filename,
                        sourceFrameCount: item.sourceFrameCount, wasResized: item.wasResized))
                })
                defaultDrafts = loaded.snapshot.defaults; unconfirmedByDevice = loaded.snapshot.pendingUploads
                completedFallbacks = loaded.snapshot.completedFallbacks ?? []
            } catch {
                message = NSLocalizedString("未能恢复本地素材草稿，请重新选择文件。本次未更改键盘。", comment: "")
            }
        }
    }
    private func persistDrafts() {
        guard !isLoadingDrafts, let store = draftStore else { return }
        storageRevision &+= 1
        let revision = storageRevision
        let snapshot = StudioResourceDraftStore.Snapshot(items: drafts.values.map {
            .init(entry: $0.payload.entryID, bytes: $0.payload.bytes, checksum: $0.payload.crc32,
                  frameCount: $0.payload.frameCount, previewPNG: $0.previewPNG, filename: $0.filename,
                  sourceFrameCount: $0.sourceFrameCount, wasResized: $0.wasResized)
        }, defaults: defaultDrafts,
           completedFallbacks: completedFallbacks.isEmpty ? nil : completedFallbacks,
           unconfirmedByDevice: unconfirmedByDevice)
        let task = Task { try await store.save(snapshot, revision: revision) }
        persistenceTask = task
        Task { @MainActor in
            do { try await task.value }
            catch {
                guard self.storageRevision == revision else { return }
                self.message = NSLocalizedString("素材草稿未能保存到本机，请保留当前窗口并重试。", comment: "")
            }
        }
    }
    func flushDraftPersistence() async throws { try await persistenceTask?.value }
    var draft: Draft? { drafts[entry] }
    var selected: WS3ResourceReadback? { display?.resources.first { $0.id == entry } }
    func readback(for entry: UInt8, on connectedDeviceID: String?) -> WS3ResourceReadback? {
        guard let connectedDeviceID, deviceID == connectedDeviceID else { return nil }
        return display?.resources.first { $0.id == entry }
    }

    private func syncConfirmedArtworkStore() {
        guard let deviceID, let display else { return }
        StudioConfirmedLCDArtworkStore.shared.update(
            deviceID: deviceID,
            display: display,
            drafts: drafts,
            unconfirmed: unconfirmed
        )
    }

    var canWrite: Bool { !isBusy && !isPreparing && (draft != nil || defaultDrafts.contains(entry)) && selected != nil && selected?.writeState != .writing }
    var dirtyEntries: Set<UInt8> {
        Set(drafts.compactMap { id, draft in
            guard let actual = display?.resources.first(where: { $0.id == id }),
                  WS3ResourceMetadataComparison(payload: draft.payload, resource: actual) == .matches,
                  !unconfirmed.contains(id) else { return id }
            return nil
        }).union(defaultDrafts)
    }

    var screenDirtyEntries: Set<UInt8> {
        // Never rebuild animation payloads from a SwiftUI summary render.
        dirtyEntries.filter { $0 >= 16 || $0 % 4 != 0 || completedFallbacks.contains($0) }
    }

    func select(mode: AhaKeyModeSlot) {
        selectEntry(UInt8(mode.rawValue * 4 + 1))
    }
    func selectPresentation(_ presentation: WS3PresentationMode, mode: AhaKeyModeSlot) {
        if StudioScreenArtworkPlan.entries(mode: mode.rawValue, presentation: presentation).contains(entry) { return }
        selectEntry(presentation == .multi ? 16 : UInt8(mode.rawValue * 4 + 1))
    }

    /// Called only for an explicitly confirmed screen write. Existing hidden
    /// idle drafts are not migrated or discarded merely by opening the editor.
    func stageCompletedFallback(mode: AhaKeyModeSlot) throws {
        guard !isBusy, !isPreparing else { return }
        let completed = UInt8(mode.rawValue * 4 + 3), idle = completed - 3
        guard dirtyEntries.contains(completed) else { return }
        if defaultDrafts.contains(completed) {
            completedFallbacks.insert(idle)
            drafts[idle] = nil; defaultDrafts.insert(idle)
        } else if let source = drafts[completed] {
            let payload = try StudioScreenArtworkPlan.fallback(source.payload)
            drafts[idle] = Draft(payload: payload, thumbnail: source.thumbnail, previewPNG: source.previewPNG,
                filename: source.filename, sourceFrameCount: source.sourceFrameCount, wasResized: source.wasResized)
            defaultDrafts.remove(idle)
            completedFallbacks.insert(idle)
        }
    }

    func selectEntry(_ target: UInt8) {
        guard !isBusy, !isPreparing, target < 19 else { return }
        entry = target
        message = nil; conflict = nil; confirmsUpload = false; confirmsRestore = false
    }
    func cancel(ble: AhaKeyBLEManager) {
        let wasReading = isReading
        preparation?.cancel(); operation?.cancel()
        if wasReading {
            operationID = nil; operation = nil; isBusy = false; isReading = false
        }
        if ble.isConfigurationOperationInProgress { ble.cancelConfigurationOperation() }
    }
    func discardSelection() {
        guard !isBusy, !isPreparing else { return }
        discardCompletedFallback(for: entry)
        drafts[entry] = nil
        defaultDrafts.remove(entry)
        message = nil; conflict = nil; confirmsUpload = false
    }

    private func discardCompletedFallback(for entry: UInt8) {
        guard entry < 16 else { return }
        let idle = entry - entry % 4
        guard completedFallbacks.contains(idle), entry % 4 == 0 || entry % 4 == 3 else { return }
        drafts[idle] = nil; defaultDrafts.remove(idle); completedFallbacks.remove(idle)
    }

    func canChooseDefault(on connectedDeviceID: String?) -> Bool {
        guard !isBusy, !isPreparing, !defaultDrafts.contains(entry) else { return false }
        guard let actual = readback(for: entry, on: connectedDeviceID) else { return true }
        return actual.writeState != .writing && !WS3ResourceRestoreCommand.reportsDefault(actual)
    }

    func chooseDefault(on connectedDeviceID: String?) {
        guard canChooseDefault(on: connectedDeviceID) else { return }
        drafts[entry] = nil; defaultDrafts.insert(entry); message = nil
    }

    func read(ble: AhaKeyBLEManager, session: StudioInspectorSession, verifying: Bool = false,
              onLegacy: (() -> Void)? = nil,
              completion: ((Bool) -> Void)? = nil) {
        read(session: session, verifying: verifying, onLegacy: onLegacy, completion: completion) {
            do {
                return try await ble.readWS3DisplayForEditing()
            } catch OLEDUploadError.unsupportedReadOnlyProfile where onLegacy != nil &&
                ble.firmwareCapabilityProfile?.identity == .legacy {
                return nil
            }
        }
    }

    func read(session: StudioInspectorSession, verifying: Bool = false,
              onLegacy: (() -> Void)? = nil, completion: ((Bool) -> Void)? = nil,
              readDisplay: @escaping @MainActor () async throws -> WS3DisplaySnapshot?) {
        let target = entry, payload = draft?.payload
        perform(session: session, reading: true, completion: { succeeded in
            completion?(succeeded && self.display != nil)
        }) {
            self.display = nil; self.deviceID = nil; self.conflict = nil
            let result = try await session.withConnection(rebindEditingDeviceAfterRead: true) { context in
                (context.deviceID, try await readDisplay())
            }
            guard let snapshot = result.1 else { onLegacy?(); return }
            self.deviceID = result.0; self.display = snapshot
            self.message = NSLocalizedString("已读取当前设置：键盘素材信息。", comment: "")
            if verifying, let payload, let actual = snapshot.resources.first(where: { $0.id == target }) {
                switch WS3ResourceMetadataComparison(payload: payload, resource: actual) {
                case .matches: self.message = NSLocalizedString("所选文件与最近读回的素材元数据一致；实际画面仍需在键盘确认。", comment: "")
                case .different: self.message = NSLocalizedString("所选文件与最近读回的素材元数据不同；本次核对未更改键盘。", comment: "")
                case .noValidCustomResource: self.message = NSLocalizedString("此位置未读到有效自定义素材；选择文件不会自动上传。", comment: "")
                }
            }
        }
    }

    func prepare(_ url: URL) {
        guard !isBusy, !isLoadingDrafts else { return }
        preparation?.cancel()
        let target = entry
        defaultDrafts.remove(target)
        drafts[target] = nil; isPreparing = true; message = nil
        preparation = Task { @MainActor in
            defer { isPreparing = false }
            let worker = Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let prepared = try OLEDFrameEncoder.adaptedFrames(at: url,
                    maximumFrames: Int(WS3ResourceReadback.maximumFrames(target)))
                return (try WS3ResourcePayload(entryID: target, frames: prepared.frames), prepared)
            }
            do {
                let value = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                try Task.checkCancellation()
                drafts[target] = Draft(payload: value.0, thumbnail: NSImage(data: value.1.previewPNG), previewPNG: value.1.previewPNG,
                    filename: url.lastPathComponent, sourceFrameCount: value.1.sourceFrameCount, wasResized: value.1.wasResized)
            } catch { if !(error is CancellationError) { message = error.localizedDescription } }
        }
    }

    func write(ble: AhaKeyBLEManager, session: StudioInspectorSession, restoring: Bool = false,
               completion: ((Bool) -> Void)? = nil) {
        let target = entry
        guard let baseline = selected, let deviceID, restoring || canWrite else { completion?(false); return }
        let payload = draft?.payload
        guard restoring || payload?.entryID == target else { completion?(false); return }
        confirmsRestore = false; confirmsUpload = false; conflict = nil
        var confirmed = false
        perform(session: session, completion: { completion?($0 && confirmed) }) {
            let result: (snapshot: WS3DisplaySnapshot, changed: Bool) = try await session.withConnection(expectedDeviceID: deviceID) { context in
                // Every lease obtains the complete CP2 proof; cached facts never authorize a write.
                let fresh = try await ble.readWS3DisplayForEditing()
                guard let actual = fresh.resources.first(where: { $0.id == target }) else { throw Failure.missingReadback }
                guard actual == baseline else {
                    return (fresh, true)
                }
                try Task.checkCancellation()
                self.unconfirmedByDevice[deviceID, default: []].insert(target)
                try await self.flushDraftPersistence()
                try session.validate(context)
                let confirmed: WS3ResourceReadback
                if restoring {
                    confirmed = try await ble.restoreWS3ResourceDefault(entry: target, baseline: fresh)
                } else {
                    guard let payload else { throw Failure.missingReadback }
                    confirmed = try await ble.uploadWS3Resource(payload, baseline: fresh)
                    if let preview = ble.resourceUploadPreview, preview.entry == target, let old = self.drafts[target] {
                        self.drafts[target] = Draft(payload: old.payload, thumbnail: NSImage(data: preview.png),
                            previewPNG: preview.png, filename: old.filename, sourceFrameCount: old.sourceFrameCount, wasResized: true)
                    }
                }
                return (WS3DisplaySnapshot(generation: fresh.generation, brightness: fresh.brightness,
                    resources: fresh.resources.map { $0.id == target ? confirmed : $0 }), false)
            }
            if result.changed {
                self.conflict = .init(entry: target, deviceID: deviceID, snapshot: result.snapshot, restoring: restoring)
                return
            }
            self.display = result.snapshot
            if let pending = self.unconfirmedByDevice[deviceID] {
                let remaining = pending.subtracting([target])
                self.unconfirmedByDevice[deviceID] = remaining.isEmpty ? nil : remaining
            }
            if restoring { self.drafts[target] = nil; self.defaultDrafts.remove(target) }
            confirmed = true
            self.message = NSLocalizedString(restoring ? "此画面已恢复默认，请在键盘上确认效果。" :
                "画面已写入，请在键盘上确认效果。", comment: "")
            self.writeCompleted.send(.init(succeeded: true, message: Self.title(target) + "\n" + (self.message ?? "")))
        }
    }

    @discardableResult
    func adopt(_ value: Conflict, discardDraft: Bool) -> Bool {
        guard !isBusy, deviceID == value.deviceID else { return false }
        display = value.snapshot
        if discardDraft { discardCompletedFallback(for: value.entry); drafts[value.entry] = nil; defaultDrafts.remove(value.entry) }
        conflict = nil
        return true
    }

    private func perform(session: StudioInspectorSession, reading: Bool = false, completion: ((Bool) -> Void)? = nil,
                         action: @escaping @MainActor () async throws -> Void) {
        guard !isBusy, !session.isBusy, !isPreparing else { completion?(false); return }
        isBusy = true; isReading = reading; message = nil
        let id = UUID(); operationID = id
        operation = Task { @MainActor in
            var succeeded = false
            defer {
                if operationID == id {
                    isReading = false; isBusy = false; operation = nil; operationID = nil; completion?(succeeded)
                }
            }
            do { try await action(); succeeded = true }
            catch {
                if operationID == id { message = KeyboardSettingsFeedback.message(for: error) }
            }
        }
    }

    static func title(_ id: UInt8) -> String {
        let states = ["默认画面", "进行中", "等待处理", "已完成"].map { NSLocalizedString($0, comment: "") }
        if id >= 16 { return NSLocalizedString("多任务", comment: "") + " · " + states[Int(id - 15)] }
        return (AhaKeyModeSlot(rawValue: Int(id / 4))?.name ?? "") + " · " + states[Int(id % 4)]
    }
}
