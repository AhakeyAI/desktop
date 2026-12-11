import CoreBluetooth
import Foundation

enum BluetoothSetupState: Equatable {
    case checking
    case permissionNeeded
    case restartRequired
    case powerOff
    case ready

    init(permissionGranted: Bool, powerState: CBManagerState, authorizationChangedExternally: Bool = false) {
        if authorizationChangedExternally {
            self = .restartRequired
            return
        }
        guard permissionGranted else {
            self = .permissionNeeded
            return
        }
        switch powerState {
        case .poweredOn: self = .ready
        case .poweredOff: self = .powerOff
        default: self = .checking
        }
    }

    var statusText: String {
        switch self {
        case .checking: return NSLocalizedString("检查中", comment: "")
        case .permissionNeeded: return NSLocalizedString("待授权", comment: "")
        case .restartRequired: return NSLocalizedString("待重启生效", comment: "")
        case .powerOff: return NSLocalizedString("蓝牙已关闭", comment: "")
        case .ready: return NSLocalizedString("已开启", comment: "")
        }
    }

    var actionTitle: String? {
        switch self {
        case .permissionNeeded: return NSLocalizedString("去设置", comment: "")
        case .restartRequired: return NSLocalizedString("重启生效", comment: "")
        case .powerOff: return NSLocalizedString("打开蓝牙", comment: "")
        case .checking, .ready: return nil
        }
    }
}
