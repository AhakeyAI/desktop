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
/// CoreBluetooth target, while a pause remains durable until a verified manual connection.
public final class MacPairingDirectory {
    private let store: BLEPairingStateStore
    private let devices: () -> [MacPairingRecord]?
    private var previouslyConnected: Set<String>?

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
        if systemConnected { observeConnectedTarget(target) }
        switch status(for: target) {
        case .paired:
            return true
        case .forgotten:
            pause(target)
            return false
        case .unknown, .manualRequired:
            return false
        }
    }

    public func observeConnectedDevices() {
        guard let current = connectedAddresses(from: devices()) else {
            previouslyConnected = nil
            return
        }
        previouslyConnected = current
    }

    public func observeConnectedTarget(_ target: UUID) {
        guard let current = connectedAddresses(from: devices()) else { return }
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
