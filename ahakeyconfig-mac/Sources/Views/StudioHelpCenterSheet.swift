import SwiftUI

struct StudioHelpCenterSheet: View {
    private struct Topic: Decodable, Identifiable {
        struct Section: Decodable {
            let heading: String
            let body: String
            let illustration: String?
        }

        let id: String
        let title: String
        let icon: String
        let sections: [Section]

        static let bundled: [Self] = {
            guard let url = Bundle.main.url(forResource: "StudioHelp", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let topics = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
            return topics
        }()
    }

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = Topic.bundled.first?.id
    @State private var preview: Illustration?

    private struct Illustration: Identifiable {
        let id: String
        let title: String
        let image: NSImage
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "book.closed.fill").foregroundStyle(.tint)
                Text("AhaKey Studio 帮助中心").font(.title3.weight(.semibold))
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(.thinMaterial)
            Divider()

            HStack(spacing: 0) {
                if !Topic.bundled.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(Topic.bundled) { topic in
                                let selected = selectedID == topic.id
                                Button { selectedID = topic.id } label: {
                                    Label(topic.title, systemImage: topic.icon)
                                        .font(.callout.weight(selected ? .semibold : .regular))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(selected ? Color.accentColor.opacity(0.16) : .clear,
                                                    in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(11)
                    }
                    .frame(width: 188)
                    .background(Color(nsColor: .controlBackgroundColor))
                    Divider()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let topic = Topic.bundled.first(where: { $0.id == selectedID }) {
                            Label(topic.title, systemImage: topic.icon)
                                .font(.title2.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                            ForEach(topic.sections.indices, id: \.self) { index in
                                let section = topic.sections[index]
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(section.heading).font(.headline).accessibilityAddTraits(.isHeader)
                                    Text(section.body)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                    if let name = section.illustration,
                                       let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Help"),
                                       let image = NSImage(contentsOf: url) {
                                        Button {
                                            preview = Illustration(id: name, title: section.heading, image: image)
                                        } label: {
                                            Image(nsImage: image)
                                                .resizable()
                                                .scaledToFit()
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                                .overlay(alignment: .bottomTrailing) {
                                                    Image(systemName: "magnifyingglass.plus")
                                                        .foregroundStyle(.white)
                                                        .padding(8)
                                                        .background(.black.opacity(0.78), in: Circle())
                                                        .padding(8)
                                                }
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(Text(section.heading))
                                        .accessibilityHint(Text("查看大图"))
                                        .help(Text("查看大图"))
                                    }
                                }
                            }
                        } else {
                            Text("暂时无法载入帮助内容").foregroundStyle(.secondary)
                        }
                        StudioSupportPageFooter()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .id(selectedID)
            }
        }
        .frame(width: 880, height: 620)
        .sheet(item: $preview) { illustration in
            IllustrationSheet(illustration: illustration)
        }
    }

    private struct IllustrationSheet: View {
        let illustration: Illustration
        @Environment(\.dismiss) private var dismiss
        @State private var fullSize = false

        var body: some View {
            VStack(spacing: 0) {
                HStack {
                    Text(illustration.title).font(.headline)
                    Spacer()
                    Button(fullSize ? "适应窗口" : "原始大小") { fullSize.toggle() }
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                .padding(14)
                Divider()
                GeometryReader { geometry in
                    if fullSize {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: illustration.image)
                                .fixedSize()
                                .accessibilityLabel(Text(illustration.title))
                        }
                    } else {
                        Image(nsImage: illustration.image)
                            .resizable()
                            .scaledToFit()
                            .padding(12)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .accessibilityLabel(Text(illustration.title))
                    }
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
            .frame(minWidth: 820, idealWidth: 1020, minHeight: 560, idealHeight: 730)
        }
    }
}
