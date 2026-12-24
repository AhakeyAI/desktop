import Foundation

/// Serialize launchd and policy-lock work without blocking AppKit. A request can
/// lose ownership while queued or while running. Never overlap a replacement
/// with an in-flight operation, even when its result has been revoked.
@MainActor
final class AgentHandoffQueue {
    private let worker = DispatchQueue(label: "labs.aha.studio.agent-handoff", qos: .userInitiated)
    private var tail: Task<Void, Never>?

    func run<T>(isCurrent: @escaping @MainActor () -> Bool,
                _ work: @escaping @Sendable () -> T) async -> T? {
        let previous = tail
        let task = Task { @MainActor () -> T? in
            await previous?.value
            guard isCurrent() else { return nil }
            let value: T = await withCheckedContinuation { continuation in
                worker.async { continuation.resume(returning: work()) }
            }
            return isCurrent() ? value : nil
        }
        tail = Task { _ = await task.value }
        return await task.value
    }
}
