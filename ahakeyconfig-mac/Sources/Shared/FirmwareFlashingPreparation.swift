import Foundation

/// Display-only connection history; never grants firmware compatibility or write authority.
public struct FirmwareFlashingPreparation: Codable, Equatable, Sendable {
    public private(set) var deviceUUID: UUID?
    public private(set) var catalogKey: String?

    public init() {}

    public var hardware: Hardware? {
        guard deviceUUID != nil,
              let revision = FirmwareIdentityDisplay.hardwareRevision(catalogKey: catalogKey) else { return nil }
        return Hardware(rawValue: revision)
    }

    /// Old factory firmware cannot report a catalog key. Use its HW1 ISP
    /// procedure as the default, without inventing a verified device identity.
    public var hardwareForFlashing: Hardware { hardware ?? .hw1 }

    public func matchesCatalogReadback(deviceUUID: UUID, identity: FirmwareCatalogIdentity) -> Bool {
        guard self.deviceUUID == deviceUUID else { return false }
        switch identity {
        case .key(let key): return catalogKey == key
        case .legacy: return catalogKey == nil
        case .readFailed: return false
        }
    }

    /// Selecting a different device immediately discards the previous instructions.
    /// Reconnecting the same device keeps its last readback until a new one arrives.
    public mutating func selectDevice(_ uuid: UUID?) {
        guard deviceUUID != uuid else { return }
        deviceUUID = uuid
        catalogKey = nil
    }

    public mutating func record(deviceUUID uuid: UUID, catalogKey key: String?) {
        selectDevice(uuid)
        catalogKey = key.flatMap { FirmwareReleaseCatalog.validKey($0) ? $0 : nil }
    }

    public enum Hardware: String, Sendable {
        case hw1 = "HW1"
        case hw2 = "HW2"

        public var preparationTip: String {
            switch self {
            case .hw1:
                return NSLocalizedString("当前为HW1.0烧录步骤。HW2.0同时按下语音键+电源键即可", comment: "")
            case .hw2:
                return NSLocalizedString("HW2 为解决电池过充卡死问题，已拆分为两条供电链路，因此烧录供电时需要同时按住电源键。", comment: "")
            }
        }

        public var holdInstruction: String {
            switch self {
            case .hw1: return NSLocalizedString("按住语音键。", comment: "")
            case .hw2: return NSLocalizedString("同时按住语音键和电源键。", comment: "")
            }
        }

        public var usbInstruction: String {
            switch self {
            case .hw1: return NSLocalizedString("按住语音键后，接入支持数据传输的 USB 线供电。", comment: "")
            case .hw2: return NSLocalizedString("同时按住语音键和电源键后，接入支持数据传输的 USB 线供电。", comment: "")
            }
        }
    }
}
