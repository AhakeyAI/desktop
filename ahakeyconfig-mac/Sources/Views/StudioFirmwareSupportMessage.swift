import AhaKeyConfigShared
import SwiftUI

private struct OpenStudioFirmwareUpgradeKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var openStudioFirmwareUpgrade: (() -> Void)? {
        get { self[OpenStudioFirmwareUpgradeKey.self] }
        set { self[OpenStudioFirmwareUpgradeKey.self] = newValue }
    }
}

struct StudioFirmwareSupportMessage: View {
    @Environment(\.openStudioFirmwareUpgrade) private var upgrade
    let message: String
    var knownLimitation = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(message).textSelection(.enabled)
            if let upgrade, knownLimitation || Self.supportsUpgradeLink(message) {
                Button("去升级", action: upgrade)
                    .buttonStyle(.link)
                    .fixedSize()
            }
        }
        .font(.caption)
    }

    static func supportsUpgradeLink(_ message: String) -> Bool {
        [
            OLEDUploadError.unsupportedReadOnlyProfile.localizedDescription,
            OLEDUploadError.unsupportedWS3Readback.localizedDescription,
            DeviceThemeTransaction.Failure.unconfirmed.localizedDescription,
        ].contains(message)
    }
}
