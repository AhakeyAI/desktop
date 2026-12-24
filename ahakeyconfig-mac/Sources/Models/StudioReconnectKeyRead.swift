import Foundation

/// One read per connection. A read or editor handoff ends when the next owner
/// actually publishes a ready connection, not after an arbitrary delay.
struct StudioReconnectKeyRead {
    private var lastDeviceID: String?
    private var needsRead = true
    private var awaitingHandoffConnection = false
    private(set) var isReading = false

    /// Returning a completed edit to the daemon is not a new physical connection.
    /// Do not clear a pending initial read or a real disconnect seen earlier.
    mutating func expectHandoff() {
        awaitingHandoffConnection = true
    }

    mutating func observeDisconnect(isHandingOff: Bool) {
        if !isReading && !isHandingOff && !awaitingHandoffConnection { needsRead = true }
    }

    /// Observe readiness even when recording or editing prevents another read.
    mutating func observeConnection(deviceID: String) {
        if !isReading, deviceID == lastDeviceID { awaitingHandoffConnection = false }
    }

    mutating func begin(deviceID: String, canRead: Bool) -> Bool {
        guard canRead, !isReading, needsRead || lastDeviceID != deviceID else { return false }
        needsRead = false
        lastDeviceID = deviceID
        awaitingHandoffConnection = false
        isReading = true
        return true
    }

    mutating func finish(movedOwnership: Bool) {
        isReading = false
        awaitingHandoffConnection = movedOwnership
    }
}
