import Foundation

enum InputMonitoringPermissionPolicy {
    static func isGranted(listenEventAccess: Bool, accessibility: Bool, confirmed: Bool) -> Bool {
        listenEventAccess && (!accessibility || confirmed)
    }

    static func needsConfirmation(listenEventAccess: Bool, accessibility: Bool, confirmed: Bool) -> Bool {
        listenEventAccess && accessibility && !confirmed
    }
}
