import Combine
import Foundation

/// One short configuration operation. Draft editing does not hold this lease.
/// The production adapter retains the existing App/Agent owner machinery.
@MainActor
final class StudioInspectorSession: ObservableObject {
    struct Access {
        let begin: () throws -> UInt64
        let isCurrent: (UInt64) -> Bool
        let isReady: () -> Bool
        let generation: () -> UInt64
        let deviceID: () -> String
        let release: (UInt64) -> Void
        let pause: () async throws -> Void
        var prepare: () async throws -> Void = {}
        var releasePreservingOwner: ((UInt64) -> Void)? = nil
    }

    enum Failure: Error, LocalizedError, Equatable {
        case busy, connectionTimeout, ownershipChanged, deviceChanged, sessionChanged
        var errorDescription: String? {
            switch self {
            case .busy: return NSLocalizedString("正在处理当前组件，请完成或取消后再操作。", comment: "")
            case .connectionTimeout: return NSLocalizedString("未能取得键盘配置连接；未开始本次操作，已尝试交还后台。", comment: "")
            case .ownershipChanged: return NSLocalizedString("连接归属已改变，本次操作未确认。", comment: "")
            case .deviceChanged: return NSLocalizedString("连接的键盘已改变，请重新读取后操作。", comment: "")
            case .sessionChanged: return NSLocalizedString("键盘连接已更新，本次操作未确认；已发出的修改可能生效。", comment: "")
            }
        }
    }

    struct Context: Equatable {
        let deviceID: String
        let generation: UInt64
    }

    @Published private(set) var isBusy = false
    @Published private(set) var editingDeviceID: String?
    private var hasEditingScope = false
    private let access: Access
    private let timeout: Duration
    private let workspaceDeviceID: String?
    private var activeLease: UInt64?
    private var activeOperationID: UUID?
    private var activeRelease: ((UInt64) -> Void)?

    init(access: Access, timeout: Duration = .seconds(15), workspaceDeviceID: String? = nil) {
        self.access = access
        self.timeout = timeout
        self.workspaceDeviceID = workspaceDeviceID
    }

    /// Fix the device for an editing visit without taking the BLE lease. When
    /// initially unknown, only this session's first connection may establish it.
    @discardableResult
    func beginEditing(deviceID: String?, isConnected: Bool) -> Bool {
        guard !isBusy, !hasEditingScope else { return false }
        hasEditingScope = true
        editingDeviceID = isConnected ? Self.normalizedDeviceID(deviceID) : nil
        return true
    }

    func endEditing() {
        hasEditingScope = false
        editingDeviceID = nil
    }

    /// The caller captures a component target before entering. `Context` is
    /// usable only inside the operation, never as authorization for a later save.
    func withConnection<Value>(expectedDeviceID: String? = nil,
                               rebindEditingDeviceAfterRead: Bool = false,
                               backgroundRead: Bool = false,
                               operation: (Context) async throws -> Value) async throws -> Value {
        guard !isBusy else { throw Failure.busy }
        try Task.checkCancellation()
        let operationID = UUID()
        activeOperationID = operationID
        isBusy = true
        var lease: UInt64?
        defer {
            if activeOperationID == operationID {
                if let lease, access.isCurrent(lease) { activeRelease?(lease) }
                activeLease = nil
                activeRelease = nil
                activeOperationID = nil
                isBusy = false
            }
        }
        let acquiredLease = try access.begin()
        lease = acquiredLease
        activeLease = acquiredLease
        activeRelease = backgroundRead ? access.releasePreservingOwner ?? access.release : access.release
        if !backgroundRead { try await access.prepare() }
        guard access.isCurrent(acquiredLease) else { throw Failure.ownershipChanged }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while true {
            try Task.checkCancellation()
            guard access.isCurrent(acquiredLease) else { throw Failure.ownershipChanged }
            if access.isReady() { break }
            guard ContinuousClock.now < deadline else { throw Failure.connectionTimeout }
            try await access.pause()
        }
        let context = Context(deviceID: access.deviceID(), generation: access.generation())
        guard Self.normalizedDeviceID(context.deviceID) != nil,
              workspaceDeviceID.map({ $0 == context.deviceID }) ?? true,
              rebindEditingDeviceAfterRead || (editingDeviceID.map { $0 == context.deviceID } ?? true),
              expectedDeviceID.map({ $0 == context.deviceID }) ?? true else { throw Failure.deviceChanged }
        if hasEditingScope, editingDeviceID == nil, !rebindEditingDeviceAfterRead { editingDeviceID = context.deviceID }
        let result = try await operation(context)
        try Task.checkCancellation()
        try validate(context)
        // Only the explicit artwork read may replace the editing target,
        // after its fresh snapshot has been validated on the same connection.
        if hasEditingScope, rebindEditingDeviceAfterRead { editingDeviceID = context.deviceID }
        return result
    }

    func cancelCurrentOperation() {
        let lease = activeLease, release = activeRelease
        activeLease = nil
        activeRelease = nil
        activeOperationID = nil
        isBusy = false
        if let lease, access.isCurrent(lease) { release?(lease) }
    }

    /// Recheck after an awaited read and before starting the next device command.
    func validate(_ context: Context) throws {
        try Task.checkCancellation()
        guard let lease = activeLease, access.isCurrent(lease) else { throw Failure.ownershipChanged }
        guard access.isReady(), access.generation() == context.generation else { throw Failure.sessionChanged }
        guard access.deviceID() == context.deviceID else { throw Failure.deviceChanged }
    }

    private static func normalizedDeviceID(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value != "—", value != "-" else { return nil }
        return value
    }
}
