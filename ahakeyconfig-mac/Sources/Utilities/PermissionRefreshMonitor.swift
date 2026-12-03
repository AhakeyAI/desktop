import AppKit
import Combine

/// Owns permission observation only for the lifetime of a visible permission panel.
@MainActor
final class PermissionRefreshMonitor: ObservableObject {
    typealias Schedule = (@escaping () -> Void) -> (() -> Void)
    private let notifications: NotificationCenter
    private let workspaceNotifications: NotificationCenter
    private let schedule: Schedule
    private let refresh: (Bool) -> Void
    private var running = false
    private var generation: UInt64 = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var cancelTimer: (() -> Void)?

    init(notifications: NotificationCenter = .default,
         workspaceNotifications: NotificationCenter = NSWorkspace.shared.notificationCenter,
         schedule: Schedule? = nil, refresh: @escaping (Bool) -> Void) {
        self.notifications = notifications
        self.workspaceNotifications = workspaceNotifications
        self.schedule = schedule ?? { tick in
            let timer = Timer(timeInterval: 1, repeats: true) { _ in tick() }
            RunLoop.main.add(timer, forMode: .common)
            return { timer.invalidate() }
        }
        self.refresh = refresh
    }

    func start() {
        guard !running else { return }
        running = true
        generation &+= 1
        let ticket = generation
        for (center, name) in [
            (notifications, NSApplication.didBecomeActiveNotification),
            (workspaceNotifications, NSWorkspace.didActivateApplicationNotification),
            (workspaceNotifications, NSWorkspace.didWakeNotification)
        ] {
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.running, self.generation == ticket else { return }
                    self.refresh(true)
                }
            }
            observers.append((center, observer))
        }
        cancelTimer = schedule { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.running, self.generation == ticket else { return }
                self.refresh(false)
            }
        }
        refresh(true)
    }

    func recheck() { refresh(true) }
    func stop() {
        running = false
        generation &+= 1
        cancelTimer?()
        cancelTimer = nil
        for (center, observer) in observers { center.removeObserver(observer) }
        observers.removeAll()
    }

    deinit {
        cancelTimer?()
        for (center, observer) in observers { center.removeObserver(observer) }
    }
}
