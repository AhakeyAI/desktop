import SwiftUI

enum StudioCustomerSupport {
    static let url = URL(string: "https://work.weixin.qq.com/kfid/kfc00ca7ee781639e5d")!
    static let blue = Color(red: 0.08, green: 0.38, blue: 0.85)
}

/// One outline for both the page footer and the workspace button.
private struct StudioSupportHeadset: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        let transform = CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale)
            .scaledBy(x: scale, y: scale)
        var path = Path()
        path.move(to: CGPoint(x: 4, y: 13))
        path.addLine(to: CGPoint(x: 4, y: 11))
        path.addQuadCurve(to: CGPoint(x: 12, y: 3), control: CGPoint(x: 4, y: 3))
        path.addQuadCurve(to: CGPoint(x: 20, y: 11), control: CGPoint(x: 20, y: 3))
        path.addLine(to: CGPoint(x: 20, y: 13))
        path.addRoundedRect(in: CGRect(x: 3, y: 12, width: 4, height: 6), cornerSize: CGSize(width: 1.5, height: 1.5))
        path.addRoundedRect(in: CGRect(x: 17, y: 12, width: 4, height: 6), cornerSize: CGSize(width: 1.5, height: 1.5))
        path.move(to: CGPoint(x: 19, y: 18))
        path.addQuadCurve(to: CGPoint(x: 14, y: 21), control: CGPoint(x: 19, y: 21))
        path.addLine(to: CGPoint(x: 12, y: 21))
        return path.applying(transform)
    }
}

struct StudioSupportPageFooter: View {
    var body: some View {
        VStack(spacing: 12) {
            Divider()
            Link(destination: StudioCustomerSupport.url) {
                HStack(spacing: 7) {
                    StudioSupportHeadset()
                        .stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        .frame(width: 17, height: 17)
                    Text("技术支持").font(.callout.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(StudioCustomerSupport.blue, in: Capsule())
            }
            .buttonStyle(.plain)
            .help(Text("技术支持"))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }
}

struct StudioFloatingSupportEntry: View {
    @Environment(\.openURL) private var openURL
    @AppStorage("ahakey.studio.support-position.x") private var savedX = -1.0
    @AppStorage("ahakey.studio.support-position.y") private var savedY = -1.0
    @GestureState private var dragOffset: CGSize = .zero

    private let diameter: CGFloat = 42
    private let dragSpace = "studio-support-drag"
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let origin = clamped(
                savedX >= 0 && savedY >= 0
                    ? CGPoint(x: savedX * size.width, y: savedY * size.height)
                    : CGPoint(x: size.width - 51, y: size.height - 101),
                in: size)
            let position = clamped(CGPoint(x: origin.x + dragOffset.width, y: origin.y + dragOffset.height), in: size)
            Button {
                openURL(StudioCustomerSupport.url)
            } label: {
                StudioSupportHeadset()
                    .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                    .frame(width: 20, height: 20)
                    .foregroundStyle(.white)
                    .frame(width: diameter, height: diameter)
                    .background(StudioCustomerSupport.blue, in: Circle())
                    .contentShape(Circle())
                    .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("技术支持"))
            .help(Text("技术支持"))
            .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named(dragSpace))
                .updating($dragOffset) { value, offset, _ in offset = value.translation }
                .onEnded { value in
                    guard size.width > 0, size.height > 0 else { return }
                    let end = clamped(CGPoint(x: origin.x + value.translation.width,
                                              y: origin.y + value.translation.height), in: size)
                    savedX = end.x / size.width
                    savedY = end.y / size.height
                })
            .position(position)
        }
        .coordinateSpace(name: dragSpace)
    }

    private func clamped(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let margin = diameter / 2 + 8
        return CGPoint(x: min(max(point.x, margin), max(margin, size.width - margin)),
                       y: min(max(point.y, margin), max(margin, size.height - margin - 45)))
    }
}
