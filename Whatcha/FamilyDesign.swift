import SwiftUI

// Native roles from openonion/design tokens.css.
enum FamilyDesign {
    private static func rgb(_ value: Int) -> UIColor {
        UIColor(red: CGFloat(value >> 16) / 255,
                green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func role(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    static let paper = role(0xE9ECF0, 0x0F1411)
    static let surface = role(0xFFFFFF, 0x171B20)
    static let well = role(0xF3F5F7, 0x0C1014)
    static let text = role(0x0F1411, 0xF3F5F7)
    static let muted = role(0x565E68, 0xA3AAB3)
    static let border = role(0xD6DAE0, 0x30353C)
    static let success = role(0x0B7A44, 0x22D27A)
    static let danger = role(0xC62828, 0xF87171)
    static let dangerSoft = role(0xFBE9E9, 0x381C20)
    static let body = Font.custom("OOJakarta-Regular", size: 16, relativeTo: .body)
    static let bodyLeading: CGFloat = max(0, 16 * 1.6 - (UIFont(name: "OOJakarta-Regular", size: 16)?.lineHeight ?? 20))
    static let button = Font.custom("OOJakarta-SemiBold", size: 16, relativeTo: .body)
    static let title = Font.custom("OOBricolage-Heading", size: 24, relativeTo: .title2)
    static let mono = Font.custom("OOMono-Medium", size: 16, relativeTo: .body)
    static let green = Color(uiColor: rgb(0x22D27A))
    static let ink = Color(uiColor: rgb(0x0F1411))
    static let primaryLabel = role(0xFFFFFF, 0x0F1411)
}

struct FamilyMessageType: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var spacing = FamilyDesign.bodyLeading

    func body(content: Content) -> some View {
        content.font(FamilyDesign.body).lineSpacing(spacing)
    }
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
        let fill = kind == .confirm ? FamilyDesign.green : (kind == .start ? FamilyDesign.text : FamilyDesign.surface)
        let label = kind == .confirm ? FamilyDesign.ink : (kind == .start ? FamilyDesign.primaryLabel : FamilyDesign.text)
        return configuration.label
            .transaction { $0.animation = nil }
            .font(FamilyDesign.button)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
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
    @State private var showingDemo = false
    let parent: () -> Void
    let child: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { bounds in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 32)
                    Image("AppMark").resizable().frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                    .accessibilityHidden(true)
                    Text("在干嘛")
                        .font(FamilyDesign.title)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 24)
                    Text("和家人聊聊今天的事")
                        .font(FamilyDesign.body).foregroundStyle(FamilyDesign.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                    Spacer(minLength: 48)
                    Button("我是家长", action: parent)
                        .buttonStyle(FamilyAction(.start))
                    Button("我是孩子", action: child)
                        .buttonStyle(FamilyAction(.secondary))
                        .padding(.horizontal, typeSize.isAccessibilitySize ? 0 : 16)
                        .padding(.top, 16)
                    FamilyDemoLink(showing: $showingDemo).padding(.horizontal, 8).padding(.top, 16)
                    FamilyPrivacy()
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
        .familyDemo(isPresented: $showingDemo)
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

struct FamilyPrivacy: View {
    @State private var showing = false

    var body: some View {
        Button("隐私政策") { showing = true }
            .sheet(isPresented: $showing) { FamilyPolicy() }
    }
}

struct FamilyPolicy: View {
    @Environment(\.dismiss) private var dismiss
    private var policy: String {
        guard let url = Bundle.main.url(forResource: "PRIVACY", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return String(localized: "无法读取隐私政策")
        }
        let sections = text.components(separatedBy: "## 中文")
        let english = Bundle.main.preferredLocalizations.first == "en"
        return english ? sections[0].components(separatedBy: "## English").last ?? text : sections.last ?? text
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(policy.replacingOccurrences(of: "**", with: "")).textSelection(.enabled).padding()
                    .accessibilityIdentifier("family-policy-content")
            }
            .navigationTitle("隐私政策")
            .toolbar { Button("关闭") { dismiss() } }
        }
    }
}

struct FamilyHold: View {
    let name: String
    let consequence: String
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var pressing = false
    @State private var confirmed = false

    private func commit() {
        guard !confirmed else { return }
        confirmed = true
        dismiss()
        confirm()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(name).font(FamilyDesign.title)
                Text(consequence)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Text("按住确认")
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(FamilyDesign.button)
                    .foregroundStyle(FamilyDesign.danger)
                    .padding().frame(maxWidth: .infinity, minHeight: 48)
                    .background(FamilyDesign.dangerSoft, in: Capsule())
                    .opacity(pressing ? 0.65 : 1)
                    .onLongPressGesture(minimumDuration: 1, perform: commit, onPressingChanged: { pressing = $0 })
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("hold-confirm")
                    .accessibilityHint(Text(consequence))
                    .accessibilityAction(named: Text("按住确认")) { commit() }
                Button("取消") { dismiss() }.frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityIdentifier("hold-cancel")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.regularMaterial)
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}

extension View {
    @ViewBuilder
    func familyDemo(isPresented: Binding<Bool>) -> some View {
        // A covered NavigationStack can still expose its toolbar and UIKit paste control.
        // Keep the presenting screen's state, but mount only one accessibility tree.
        if isPresented.wrappedValue {
            FamilyDemo { isPresented.wrappedValue = false }
        } else {
            self
        }
    }
}

struct FamilyDemoLink: View {
    @Binding var showing: Bool
    var body: some View {
        Button("体验演示家庭") { showing = true }
            .buttonStyle(FamilyAction(.secondary))
            .accessibilityIdentifier("open-demo-family")
    }
}

/// No FamilyConnection, identity, clipboard or persistent store. Both sides of
/// the simulated invitation and chat live only for the lifetime of this view.
private struct FamilyDemo: View {
    let close: () -> Void
    @State private var invited = false
    @State private var paired = false
    @State private var asParent = false
    @State private var draft = ""
    @FocusState private var composing: Bool
    private struct Line: Identifiable {
        let id = UUID()
        let parent: Bool
        let text: String
    }
    @State private var lines = [Line(parent: true, text: String(localized: "今晚一起吃饭吗？"))]
    private var message: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("只在这部手机上模拟邀请和聊天。不会联系真实家人，退出后清空。")
                            .foregroundStyle(FamilyDesign.muted)
                        if paired {
                            Picker("选择身份", selection: $asParent) {
                                Text("我是孩子").tag(false)
                                Text("我是家长").tag(true)
                            }.pickerStyle(.menu).accessibilityIdentifier("demo-role")
                            ForEach(lines) { line in
                                let mine = asParent == line.parent
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(line.parent ? String(localized: "妈妈") : String(localized: "小雨")).font(.caption)
                                    Text(verbatim: line.text).modifier(FamilyMessageType())
                                }
                                .padding(16).foregroundStyle(mine ? FamilyDesign.ink : FamilyDesign.text)
                                .background(mine ? FamilyDesign.green : FamilyDesign.surface, in: RoundedRectangle(cornerRadius: 20))
                                .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
                                .id(line.id)
                            }
                        } else {
                            Text("以小雨的身份邀请妈妈，再替妈妈接受邀请。").font(FamilyDesign.title)
                            if invited {
                                Text("妈妈的演示邀请已生成，仅本次体验有效。")
                                Button("代妈妈接受邀请") { paired = true }
                                    .buttonStyle(FamilyAction(.confirm)).accessibilityIdentifier("demo-accept")
                            } else {
                                Button("邀请妈妈") { invited = true }
                                    .buttonStyle(FamilyAction(.start)).accessibilityIdentifier("demo-invite")
                            }
                        }
                    }.padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: lines.count) { _, _ in
                    if let last = lines.last { reader.scrollTo(last.id, anchor: .bottom) }
                }
                .safeAreaInset(edge: .bottom) {
                    if paired {
                        HStack {
                            TextField("写留言", text: $draft, axis: .vertical)
                                .focused($composing).lineLimit(1...2).accessibilityIdentifier("demo-message")
                            Button("发送") {
                                guard !message.isEmpty else { return }
                                lines.append(Line(parent: asParent, text: message))
                                draft = ""
                                composing = false
                            }.buttonStyle(.borderless).disabled(message.isEmpty)
                                .frame(minHeight: 48).accessibilityIdentifier("demo-send")
                        }.padding(.horizontal, 16).background(FamilyDesign.surface)
                    }
                }
            }
            .background(FamilyDesign.paper)
            .navigationTitle("演示家庭")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: close).accessibilityIdentifier("demo-close")
                }
            }
        }
        .foregroundStyle(FamilyDesign.text)
    }
}
