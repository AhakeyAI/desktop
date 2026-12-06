import Foundation

/// One read per connection. The read's own handoff ends when the next owner
/// actually publishes a ready connection, not after an arbitrary delay.
struct StudioReconnectKeyRead {
    private var lastDeviceID: String?
    private var needsRead = true
    private var awaitingHandoffConnection = false
    private(set) var isReading = false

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
