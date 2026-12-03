import Foundation

/// One read per connection, with a grace period for the read's own BLE handoff.
struct StudioReconnectKeyRead {
    private var lastDeviceID: String?
    private var needsRead = true
    private var ignoreLossUntil: TimeInterval = 0
    private(set) var isReading = false

    mutating func observeDisconnect(at time: TimeInterval, isHandingOff: Bool) {
        if !isReading && !isHandingOff && time >= ignoreLossUntil { needsRead = true }
    }

    mutating func begin(deviceID: String, canRead: Bool) -> Bool {
        guard canRead, !isReading, needsRead || lastDeviceID != deviceID else { return false }
        needsRead = false
        lastDeviceID = deviceID
        isReading = true
        return true
    }

    mutating func finish(at time: TimeInterval, movedOwnership: Bool) {
        isReading = false
        if movedOwnership { ignoreLossUntil = time + 5 }
    }
}
