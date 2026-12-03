import Combine

/// Visible feedback belongs to an explicit click; silent polling never changes it.
@MainActor
final class PermissionRecheckStatus: ObservableObject {
    enum State { case idle, checking, completed, failed }
    @Published private(set) var state: State = .idle
    var isChecking: Bool { state == .checking }
    var title: String {
        switch state {
        case .idle: return "重新检查"
        case .checking: return "正在检查…"
        case .completed: return "检查完成"
        case .failed: return "检查失败，重试"
        }
    }
    var symbol: String {
        switch state {
        case .idle, .checking: return "arrow.clockwise"
        case .completed: return "checkmark.circle"
        case .failed: return "exclamationmark.circle"
        }
    }
    func run(_ action: () async -> Bool) async {
        guard !isChecking else { return }
        state = .checking
        state = await action() ? .completed : .failed
    }
}
