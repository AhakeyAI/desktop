import AhaKeyConfigShared
import Combine
import Foundation

@MainActor
final class StudioDeviceThemeModel: ObservableObject {
    struct Reading {
        let deviceID: String
        let result: DeviceThemeTransaction.Result
    }
    struct Access {
        let perform: @MainActor (String?, AhaKeyDeviceTheme?) async throws -> Reading

        static func production(ble: AhaKeyBLEManager, session: StudioInspectorSession) -> Self {
            .init { expectedDeviceID, selection in
                try await session.withConnection(expectedDeviceID: expectedDeviceID) { context in
                    let result = try await ble.configureDeviceTheme(selection: selection)
                    try session.validate(context)
                    return Reading(deviceID: context.deviceID, result: result)
                }
            }
        }
    }

    @Published private(set) var confirmed: AhaKeyDeviceTheme?
    @Published private(set) var draft: AhaKeyDeviceTheme? {
        didSet {
            guard let storageKey else { return }
            if let draft { defaults.set(Int(draft.rawValue), forKey: storageKey) }
            else { defaults.removeObject(forKey: storageKey) }
        }
    }
    var selected: AhaKeyDeviceTheme? { draft ?? confirmed }
    var hasDraft: Bool { draft != nil }
    @Published private(set) var deviceID: String?
    @Published private(set) var isBusy = false
    @Published private(set) var showsError = false
    @Published private(set) var message = NSLocalizedString("读取键盘后选择 Dark / Light。", comment: "")
    private var operationID = UUID()
    private var task: Task<Void, Never>?
    private let scope: StudioDeviceScope?
    private let defaults: UserDefaults
    private let storageKey: String?

    init(scope: StudioDeviceScope? = nil, defaults: UserDefaults = .standard) {
        self.scope = scope
        self.defaults = defaults
        self.storageKey = scope?.key("ahakey.studio.theme-draft.v1")
        deviceID = scope?.deviceID
        if let storageKey, let raw = defaults.object(forKey: storageKey) as? Int, let byte = UInt8(exactly: raw) {
            draft = AhaKeyDeviceTheme(rawValue: byte)
        }
    }

    func read(deviceID: String?, using access: Access, completion: (() -> Void)? = nil) {
        run(selection: nil, expectedDeviceID: deviceID, using: access, completion: completion)
    }

    /// Choosing a tab only stages a local draft. Device I/O is reserved for
    /// the screen editor's explicit Write to Keyboard submission.
    func choose(_ theme: AhaKeyDeviceTheme) {
        guard !isBusy, confirmed != nil, deviceID != nil else { return }
        draft = theme == confirmed ? nil : theme
        showsError = false
    }

    func writeDraft(expectedDeviceID: String, using access: Access) async throws {
        guard !isBusy else { throw StudioInspectorSession.Failure.busy }
        guard let selection = draft else { return }
        guard deviceID == expectedDeviceID, confirmed != nil else { throw StudioInspectorSession.Failure.deviceChanged }
        let id = UUID()
        operationID = id
        isBusy = true; showsError = false
        message = NSLocalizedString("正在保存主题…", comment: "")
        defer { if operationID == id { isBusy = false } }
        do {
            let reading = try await access.perform(expectedDeviceID, selection)
            try Task.checkCancellation()
            guard operationID == id else { throw CancellationError() }
            guard reading.deviceID == expectedDeviceID else { throw StudioInspectorSession.Failure.deviceChanged }
            confirmed = reading.result.theme
            guard reading.result.saved, reading.result.theme == selection else {
                throw DeviceThemeTransaction.Failure.unconfirmed
            }
            if draft == selection { draft = nil }
            message = NSLocalizedString("已保存", comment: "")
        } catch {
            if operationID == id { showsError = true; message = error.localizedDescription }
            throw error
        }
    }

    func invalidateIfChanged(deviceID: String?) {
        guard let deviceID, let previous = self.deviceID, previous != deviceID else { return }
        cancel()
        confirmed = nil
        if scope == nil {
            draft = nil
            self.deviceID = nil
        }
        showsError = true
        message = NSLocalizedString("键盘已变化，请重新读取主题。", comment: "")
    }

    func cancel() {
        operationID = UUID()
        task?.cancel()
        task = nil
        isBusy = false
    }

    private func run(selection: AhaKeyDeviceTheme?, expectedDeviceID: String?, using access: Access,
                     completion: (() -> Void)? = nil) {
        guard !isBusy else { return }
        let id = UUID()
        operationID = id
        isBusy = true
        showsError = false
        message = NSLocalizedString(selection == nil ? "正在读取设备主题…" : "正在保存主题…", comment: "")
        task = Task { @MainActor in
            defer {
                if self.operationID == id {
                    self.isBusy = false
                    self.task = nil
                    completion?()
                }
            }
            do {
                let reading = try await access.perform(expectedDeviceID, selection)
                try Task.checkCancellation()
                guard self.operationID == id else { return }
                guard expectedDeviceID.map({ $0 == reading.deviceID }) ?? true else {
                    throw StudioInspectorSession.Failure.deviceChanged
                }
                if self.deviceID != reading.deviceID { self.draft = nil }
                self.deviceID = reading.deviceID
                self.confirmed = reading.result.theme
                if self.draft == self.confirmed { self.draft = nil }
                self.showsError = selection != nil && !reading.result.saved
                self.message = NSLocalizedString(selection == nil ? "已读取设备主题，由键盘掉电保存。"
                    : (reading.result.saved ? "已保存" : "读回主题与选择不一致，请稍后重试。"), comment: "")
            } catch {
                guard self.operationID == id else { return }
                self.showsError = true
                self.message = error.localizedDescription
            }
        }
    }
}
