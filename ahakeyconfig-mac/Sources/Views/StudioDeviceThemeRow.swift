import AhaKeyConfigShared
import SwiftUI

/// One inline setting above the screen editor's Single / Multi mode selector.
struct StudioDeviceThemeRow: View {
    @ObservedObject var model: StudioDeviceThemeModel
    @ObservedObject var ble: AhaKeyBLEManager
    @ObservedObject var session: StudioInspectorSession
    var blocked: Bool

    private var busy: Bool { blocked || model.isBusy || session.isBusy }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Picker(NSLocalizedString("主题风格", comment: ""), selection: Binding<AhaKeyDeviceTheme?>(
                    get: { model.selected },
                    set: { theme in
                        guard let theme, theme != model.selected, !busy else { return }
                        model.choose(theme)
                    }
                )) {
                    Text(NSLocalizedString("Light 浅色", comment: "")).tag(Optional(AhaKeyDeviceTheme.light))
                    Text(NSLocalizedString("Dark 深色", comment: "")).tag(Optional(AhaKeyDeviceTheme.dark))
                }
                .pickerStyle(.segmented)
                .font(.body)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(model.deviceID == nil || busy)
                .help(NSLocalizedString("选择后仅预览，点击“写入键盘”后保存。", comment: ""))
                Spacer(minLength: 0)
                if model.isBusy { ProgressView().controlSize(.small) }
            }
            if model.showsError {
                StudioFirmwareSupportMessage(message: model.message).foregroundStyle(.secondary)
            }
        }
        .onChange(of: ble.deviceUUIDForDisplay) { model.invalidateIfChanged(deviceID: $0) }
        .onDisappear { model.cancel() }
    }
}
