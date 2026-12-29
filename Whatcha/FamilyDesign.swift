import SwiftUI

// Native roles from openonion/design tokens.css. Parent chat keeps its familiar palette.
enum FamilyDesign {
    private static func rgb(_ value: Int) -> UIColor {
        UIColor(red: CGFloat(value >> 16) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func role(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    static let paper = role(0xFDFBF7, 0x0F1411)
    static let surface = role(0xFFFFFF, 0x161C18)
    static let well = role(0xF4F3EF, 0x0A0E0B)
    static let text = role(0x0F1411, 0xF4F3EF)
    static let muted = role(0x5F625B, 0xA8ABA4)
    static let border = role(0xE4E3DE, 0x2A2E2A)
    static let success = role(0x0B7A44, 0x22D27A)
    static let danger = role(0xC62828, 0xF87171)
    static let green = Color(uiColor: rgb(0x22D27A))
    static let ink = Color(uiColor: rgb(0x0F1411))
    static let primaryLabel = role(0xFFFFFF, 0x0F1411)
}

struct FamilyAction: ButtonStyle {
    enum Kind { case start, confirm, secondary }
    let kind: Kind
    var height: CGFloat = 48
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    init(_ kind: Kind, height: CGFloat = 48) {
        self.kind = kind
        self.height = height
    }

    func makeBody(configuration: Configuration) -> some View {
        let fill = kind == .start ? FamilyDesign.green : kind == .confirm ? FamilyDesign.text : FamilyDesign.surface
        let label = kind == .start ? FamilyDesign.ink : kind == .confirm ? FamilyDesign.primaryLabel : FamilyDesign.text
        return configuration.label
            .transaction { $0.animation = nil }
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .foregroundStyle(label)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(fill, in: Capsule())
            .overlay { if kind == .secondary { Capsule().strokeBorder(FamilyDesign.border) } }
            .contentShape(Capsule())
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reducedMotion ? 0.98 : 1)
            .animation(reducedMotion ? nil : .easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

struct FamilyEntry: View {
    let parent: () -> Void
    let child: () -> Void

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 32)
                    ZStack {
                        Image(systemName: "bubble.left.fill")
                            .font(.system(size: 88)).foregroundStyle(FamilyDesign.green)
                            .offset(x: -18, y: -14)
                        Image(systemName: "ellipsis.bubble.fill")
                            .font(.system(size: 78)).foregroundStyle(FamilyDesign.paper, FamilyDesign.text)
                            .scaleEffect(x: -1)
                            .offset(x: 24, y: 16)
                    }
                    .frame(height: 136)
                    .accessibilityHidden(true)
                    Text("在干嘛")
                        .font(.largeTitle.weight(.heavy))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 24)
                    Text("和家人聊聊今天的事")
                        .font(.title3).foregroundStyle(FamilyDesign.muted)
                        .padding(.top, 8)
                    Spacer(minLength: 48)
                    Button("我是家长", action: parent)
                        .font(.title2).buttonStyle(FamilyAction(.start, height: 64))
                    Button("我是孩子 · 管理家人", action: child)
                        .buttonStyle(FamilyAction(.secondary, height: 52))
                        .padding(.horizontal, 12)
                        .padding(.top, 16)
                    Link("隐私政策", destination: privacyPolicyURL)
                        .padding(.top, 16)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 48)
                .frame(maxWidth: 460, minHeight: bounds.size.height)
                .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(FamilyDesign.text)
        .background(FamilyDesign.paper.ignoresSafeArea())
    }
}

private struct ThreadLayout: Equatable {
    let content: CGFloat
    let viewport: CGFloat
    let nearEnd: Bool
}

private struct ThreadScrolling: ViewModifier {
    let space: String
    let height: CGFloat
    @Binding var following: Bool
    let scroll: ScrollViewProxy
    @State private var previous: ThreadLayout?

    func body(content: Content) -> some View {
        content.onGeometryChange(for: ThreadLayout.self) { proxy in
            let frame = proxy.frame(in: .named(space))
            return ThreadLayout(content: frame.height, viewport: height, nearEnd: frame.maxY <= height + 64)
        } action: { layout in
            let resized = previous?.content != layout.content || previous?.viewport != layout.viewport
            previous = layout
            // A new bubble or the keyboard can move the end without the reader scrolling away.
            if resized && following {
                if layout.content > layout.viewport { scroll.scrollTo("thread-end", anchor: .bottom) }
            } else {
                following = layout.nearEnd
            }
        }
    }
}

extension View {
    func followLatest(in space: String, height: CGFloat, following: Binding<Bool>,
                      scroll: ScrollViewProxy) -> some View {
        modifier(ThreadScrolling(space: space, height: height, following: following, scroll: scroll))
    }
}
