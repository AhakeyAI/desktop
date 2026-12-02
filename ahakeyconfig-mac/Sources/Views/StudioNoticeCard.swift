import SwiftUI

struct StudioNoticeCard: View {
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(NSLocalizedString(title, comment: "")).font(.headline)
                Spacer()
                Button(action: dismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("关闭")
            }
            Text(NSLocalizedString(message, comment: "")).font(.callout)
            HStack {
                Spacer()
                Button(NSLocalizedString(actionTitle, comment: ""), action: action)
                    .buttonStyle(.bordered)
            }
        }
        .padding(16).frame(width: 330, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
    }
}
