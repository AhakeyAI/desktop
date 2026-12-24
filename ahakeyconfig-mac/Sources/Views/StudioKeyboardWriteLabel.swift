import SwiftUI

struct StudioReadSettingsButton: View {
    let isReading: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isReading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text("设置读取中")
                }
            } else {
                Text("读取当前设置")
            }
        }
        .buttonStyle(.bordered)
    }
}

struct StudioKeyboardWriteLabel: View {
    var isBusy = false
    var systemImage: String? = nil
    var writeTitle = NSLocalizedString("写入键盘", comment: "")

    var body: some View {
        let title = isBusy ? NSLocalizedString("处理中…", comment: "") : writeTitle
        if let systemImage {
            Label(title, systemImage: systemImage)
        } else {
            Text(title)
        }
    }
}
