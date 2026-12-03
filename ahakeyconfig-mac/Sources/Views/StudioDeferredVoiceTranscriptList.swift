import SwiftUI

struct StudioDeferredVoiceTranscriptList: View {
    let items: [DeferredVoiceTranscript]
    let edit: (UUID, String) -> Void
    let copy: (DeferredVoiceTranscript) -> Bool

    @State private var expandedID: UUID?
    @State private var contentHeight: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("保留的转写").font(.callout.weight(.semibold))
                Spacer()
                Text(items.count, format: .number)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text(String(format: NSLocalizedString("%d 条转写", comment: ""), items.count)))
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items.reversed()) { item in
                        transcriptRow(item)
                        if item.id != items.first?.id { Divider() }
                    }
                }
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: ContentHeightKey.self, value: geometry.size.height)
                    }
                }
            }
            .accessibilityLabel(Text("保留的转写"))
            .frame(height: min(contentHeight, 220))
            .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.primary.opacity(0.12))
                    .allowsHitTesting(false)
            }
        }
        .padding(.top, 4)
    }

    private func transcriptRow(_ item: DeferredVoiceTranscript) -> some View {
        let expanded = expandedID == item.id
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                if item.requiresReview {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("待核对的转写").font(.caption2.weight(.medium)).foregroundStyle(.orange)
                        if !expanded {
                            Text(item.text).font(.caption).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button(expanded ? "收起" : "核对") { toggle(item.id) }
                } else {
                    Button { toggle(item.id) } label: {
                        Text(item.text)
                            .font(.caption)
                            .lineLimit(expanded ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? "收起" : "查看全文")
                    copyButton(item)
                }
            }
            if item.requiresReview && expanded {
                reviewEditor(item)
            }
        }
        .controlSize(.small)
        .padding(.vertical, 7)
        .padding(.leading, 10)
        .padding(.trailing, 14)
    }

    private func reviewEditor(_ item: DeferredVoiceTranscript) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("对照此前内容，补全后再复制。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let previous = item.previousText, !previous.isEmpty {
                Text("此前识别的内容").font(.caption.weight(.semibold))
                Text(previous).font(.caption).textSelection(.enabled)
            }
            TextEditor(text: Binding(get: { item.text }, set: { edit(item.id, $0) }))
                .font(.caption)
                .frame(height: 78)
                .accessibilityLabel(Text("待核对的转写"))
            copyButton(item)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func copyButton(_ item: DeferredVoiceTranscript) -> some View {
        Button(item.requiresReview ? "复制核对后的文字" : "复制") {
            if copy(item), expandedID == item.id { expandedID = nil }
        }
        .fixedSize()
        .disabled(item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func toggle(_ id: UUID) {
        expandedID = expandedID == id ? nil : id
    }

    private struct ContentHeightKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = max(value, nextValue())
        }
    }
}
