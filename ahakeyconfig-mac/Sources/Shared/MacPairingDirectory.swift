import CoreBluetooth
import IOBluetooth

public struct MacPairingRecord: Equatable {
    public let address: String
    public let isPaired: Bool
    public let isConnected: Bool

    public init(address: String, isPaired: Bool, isConnected: Bool) {
        self.address = address
        self.isPaired = isPaired
        self.isConnected = isConnected
    }
}

/// Shared by Studio and the Swift Agent. A binding is evidence for a known
/// CoreBluetooth target. A pairing pause is cleared by verified device status.
public final class MacPairingDirectory {
    private let store: BLEPairingStateStore
    private let devices: () -> [MacPairingRecord]?
    private var previouslyConnected: Set<String>?
    private var attemptedRecoveryAddresses: Set<String> = []

    public init(store: BLEPairingStateStore = .production(), devices: @escaping () -> [MacPairingRecord]? = {
        (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.map {
            MacPairingRecord(address: $0.addressString ?? "", isPaired: $0.isPaired(), isConnected: $0.isConnected())
        }
    }) {
        self.store = store
        self.devices = devices
    }

    public func status(for target: UUID) -> BLEPairingStatus {
        store.status(for: target, pairedAddresses: pairedAddresses(from: devices()))
    }

    public func allowsAutomaticConnection(to target: UUID, systemConnected: Bool = false) -> Bool {
        let records = devices()
        let connected = connectedAddresses(from: records)
        if systemConnected { observeConnectedTarget(target, addresses: connected) }
        switch store.status(for: target, pairedAddresses: pairedAddresses(from: records)) {
        case .paired:
            return true
        case .forgotten:
            pause(target)
            return false
        case .manualRequired:
            guard systemConnected, let address = store.binding(for: target) else { return false }
            return connected?.contains(address) == true && !attemptedRecoveryAddresses.contains(address)
        case .unknown:
            return false
        }
    }

    /// A trusted system link permits one attempt. Keep the pause until the keyboard replies.
    public func recordAutomaticRecoveryAttempt(for target: UUID) {
        guard store.status(for: target, pairedAddresses: nil) == .manualRequired,
              let address = store.binding(for: target) else { return }
        attemptedRecoveryAddresses.insert(address)
    }

    public func observeConnectedDevices() {
        guard let current = connectedAddresses(from: devices()) else {
            previouslyConnected = nil
            return
        }
        attemptedRecoveryAddresses.formIntersection(current)
        previouslyConnected = current
    }

    public func observeConnectedTarget(_ target: UUID) {
        observeConnectedTarget(target, addresses: connectedAddresses(from: devices()))
    }

    private func observeConnectedTarget(_ target: UUID, addresses: Set<String>?) {
        guard let current = addresses else { return }
        attemptedRecoveryAddresses.formIntersection(current)
        defer { previouslyConnected = current }
        guard let previous = previouslyConnected, store.binding(for: target) == nil else { return }
        let existingBindings = store.boundAddresses()
        let newAddresses = current.subtracting(previous).subtracting(existingBindings)
        if newAddresses.count == 1, let address = newAddresses.first {
            store.bind(target, to: address)
        }
    }

    public func pause(_ target: UUID) {
        store.pause(target)
    }

    public func markVerified(_ target: UUID) {
        if let address = store.binding(for: target) { attemptedRecoveryAddresses.remove(address) }
        store.markVerified(target)
    }

    private func pairedAddresses(from devices: [MacPairingRecord]?) -> Set<String>? {
        guard let devices else { return nil }
        return Set(devices.filter { $0.isPaired && !$0.address.isEmpty }.map {
            BLEPairingStateStore.normalizedAddress($0.address)
        })
    }

    private func connectedAddresses(from devices: [MacPairingRecord]?) -> Set<String>? {
        guard let devices else { return nil }
        return Set(devices.filter { $0.isPaired && $0.isConnected && !$0.address.isEmpty }.map {
            BLEPairingStateStore.normalizedAddress($0.address)
        })
    }
}

public enum BLEPairingFailure {
    public static func isPairingLoss(_ error: Error?) -> Bool {
        guard let error else { return false }
        let nsError = error as NSError
        return nsError.domain == CBError.errorDomain && nsError.code == CBError.Code.peerRemovedPairingInformation.rawValue
    }
}
