import AVFoundation
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import WhatchaCore

struct ChatScreen: View {
    @ObservedObject var model: ChatModel
    let switchRole: () -> Void
    @State private var invitation: String?
    @State private var privacy = false
    @State private var draft = ""
    @StateObject private var media = ChatMedia()
    @State private var selection: PhotosPickerItem?
    @State private var preview: Data?
    @State private var previewIsDraft = false
    @State private var photoToSend: Data?
    @State private var confirmPairingChange = false
    @State private var nearLatest = true
    @State private var slowReply = false
    @FocusState private var typing: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    private var largeText: Bool { typeSize.isAccessibilitySize }
    @ScaledMetric private var bodySize: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            if model.needsPairing { unpaired } else { chat }
        }
        .font(FamilyDesign.body)
        .foregroundStyle(FamilyDesign.text)
        .background(FamilyDesign.paper.ignoresSafeArea())
        .alert("允许第三方处理消息吗？", isPresented: $model.askingConsent) {
            Button("允许并发送") { model.allowAI() }
            Button("不允许", role: .cancel) { model.declineAI() }
        } message: {
            Text("为了生成 AI 代答和转写语音，家庭服务会将你发送的消息、照片和语音录音交给其配置的第三方 AI 和语音转写服务商处理。只有你允许后才会发送。")
        }
        .sheet(isPresented: $privacy) { FamilyPolicy() }
        .sheet(isPresented: $confirmPairingChange) {
            FamilyHold(name: model.displayName, consequence: String(localized: "请孩子发来新邀请。新配对成功后，这部手机上的旧聊天会被替换。")) {
                draft = ""
                media.cancelRecording()
                model.beginPairingReplacement()
            }
        }
        .onDisappear { media.cancelRecording() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                typing = false
                if phase == .background || media.recording { media.cancelRecording() }
            }
        }
        .task(id: scenePhase == .active ? model.childMessagesOrigin : nil) {
            if scenePhase == .active { await model.followChildMessages() }
        }
        .task(id: model.lines.first { $0.delivery == .sent }?.id) {
            slowReply = false
            guard model.lines.contains(where: { $0.delivery == .sent }) else { return }
            do {
                try await Task.sleep(for: .seconds(45))
                slowReply = true
            } catch {}
        }
        .task(id: selection) {
            guard let selection else { return }
            do {
                let jpeg = try await ChatMedia.loadPhoto(selection)
                guard !Task.isCancelled, self.selection == selection else { return }
                media.error = nil
                previewIsDraft = true
                preview = jpeg
            } catch {
                if Task.isCancelled { return }
                media.error = String(localized: "无法读取这张照片，请重新选择。")
            }
            self.selection = nil
        }
        .sheet(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }), onDismiss: {
            // Present first-send consent only after the photo sheet has gone away.
            if let photoToSend {
                self.photoToSend = nil
                sendAttachment(.photo(photoToSend))
            }
        }) {
            NavigationStack {
                Group {
                    if let preview, let image = UIImage(data: preview) {
                        Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("照片预览")
                    }
                }
                .navigationTitle("照片预览")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { preview = nil } }
                    if previewIsDraft {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("发送照片") {
                                photoToSend = preview
                                preview = nil
                            }
                        }
                    }
                }
            }
        }
    }

    private var unpaired: some View {
        VStack(spacing: 0) {
            if model.replacingPairing {
                Button("返回原来的聊天") {
                    invitation = nil
                    model.cancelPairingReplacement()
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 48)
                .padding(.vertical, 8)
                .accessibilityIdentifier("previous-chat")
            }
            if model.status == .refused { statusStrip(String(localized: "邀请过期或用过了，\n请孩子重新发一条")) }
            if model.status == .offline, let trouble = statusText(model.status) { statusStrip(NSLocalizedString(trouble, comment: "")) }
            pairingPrompt
        }
    }

    private var pairingPrompt: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(largeText ? String(localized: "粘贴孩子发来的邀请")
                         : String(localized: "复制孩子发来的整条邀请，\n再点下方「粘贴」"))
                        .font(largeText ? FamilyDesign.body : FamilyDesign.title)
                        .lineSpacing(largeText ? 2 : 8)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    FamilyPasteControl(identifier: "pairing-paste", onPaste: { value, _ in
                        if Pairing.parse(value) != nil, Pairing.childName(in: value) != nil {
                            invitation = value
                        } else {
                            invitation = nil
                            model.paste(value)
                        }
                    }, onFailure: model.needsClipboardRetry)
                        .frame(maxWidth: largeText ? .infinity : 240)
                        .frame(minHeight: max(60, bodySize * 1.8))
                    if let invitation, let name = Pairing.childName(in: invitation) {
                        Text(name).font(FamilyDesign.title)
                        Button("连接") {
                            self.invitation = nil
                            model.paste(invitation)
                        }.buttonStyle(FamilyAction(.confirm)).accessibilityIdentifier("connect-invitation")
                    }
                    if model.status == .connecting {
                        ProgressView("正在连接家人…")
                            .font(.callout)
                    } else if model.status == .offline {
                        Button("重新连接") { model.cameBack() }
                            .buttonStyle(.bordered)
                    }
                    if let error = model.pairingError {
                        Text(error)
                            .foregroundStyle(FamilyDesign.danger)
                            .font(.title3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Button("选择身份", action: switchRole)
                        Button("隐私政策") { privacy = true }
                    }
                    .font(.body)
                    .frame(minHeight: 48)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
        }
    }

    private var chat: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(largeText ? model.displayName : model.header)
                    .font(FamilyDesign.title)
                    .accessibilityIdentifier("chat-title")
                if largeText && model.status == .connecting {
                    Text("正在连接…").font(.caption).foregroundStyle(FamilyDesign.muted)
                        .accessibilityIdentifier("chat-connecting")
                }
            }
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
                .frame(maxWidth: .infinity, minHeight: 60)
                .padding(.leading, 16).padding(.trailing, 60)
                .padding(.vertical, 4)
                .accessibilityAddTraits(.isHeader)
                .overlay(alignment: .trailing) {
                    Menu {
                        Button("隐私政策") { privacy = true }
                        Button("重新配对") { confirmPairingChange = true }
                        Button("选择身份", action: switchRole)
                    } label: {
                        Image("LuEllipsis")
                            .font(.body)
                            .frame(width: 60, height: 60)
                    }
                    .accessibilityLabel("关于")
                }
            Divider()
            if largeText {
                conversation
            } else {
                notices
                if model.lines.isEmpty { emptyChat } else { conversation }
            }
            if showsComposer(model.status) { composer }
        }
    }

    @ViewBuilder private var notices: some View {
        if let trouble = statusText(model.status) { statusStrip(NSLocalizedString(trouble, comment: "")) }
        if model.confirmationFailed {
            Button("无法确认仅发送给家人，消息未发送。请更新家庭服务或重试。") { model.resumeSending() }
        }
        if model.policy == .checking && model.lines.contains(where: { $0.delivery == .queued }) {
            statusStrip(String(localized: "正在确认 App Store 地区，消息尚未发送。"))
        }
        if model.policy == .ai && model.status == .online && model.childMessagesOrigin == nil {
            Text("这条邀请只能收到 AI 代答。要收本人回复，请孩子发完整的新邀请。")
                .font(.callout).padding(8)
        } else if model.status == .online && model.directRepliesDelayed {
            statusStrip(String(localized: "本人回复暂时收不到，正在自动重试。")).font(.callout)
        }
        if slowReply && model.status == .online {
            Button("等得有点久，检查连接") { model.checkConnection() }
                .font(.callout)
                .padding(8)
        }
    }

    private func statusStrip(_ text: String) -> some View {
        HStack(spacing: 12) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 60)
        .foregroundStyle(FamilyDesign.danger)
        .background(FamilyDesign.dangerSoft)
    }

    private var emptyChat: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(showsComposer(model.status) ? String(localized: "想知道孩子在干嘛，\n就在下面问\(model.displayName)，\n打字就行") : String(localized: "还没连上，\n请让孩子帮忙看看"))
            if model.policy == .ai && model.status == .online {
                Text("AI 服务可用时可能先代答，代答不代表本人已读。")
                    .font(.callout)
            }
        }
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.leading)
        .lineSpacing(8)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var conversation: some View {
        GeometryReader { geometry in
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 16) {
                        if largeText {
                            notices
                            if model.lines.isEmpty { emptyChat.fixedSize(horizontal: false, vertical: true) }
                        }
                        ForEach(Array(model.lines.enumerated()), id: \.element.id) { index, line in
                            VStack(spacing: 16) {
                                if showsTime(index) { timeLabel(line.at) }
                                MessageRow(line: line, showAI: model.policy == .ai, agentName: model.displayName,
                                           retry: { model.retry(line) }, play: {
                                               if case .photo(let data) = line.attachment {
                                                   previewIsDraft = false
                                                   preview = data
                                               } else {
                                                   media.play(line)
                                               }
                                           })
                            }
                        }
                        if largeText, let error = media.error {
                            Text(error).font(.callout).foregroundStyle(FamilyDesign.danger)
                                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12)
                        }
                        Color.clear.frame(height: 1).id("thread-end")
                    }
                    .padding(.vertical, 8)
                    .followLatest(in: "chatViewport", height: geometry.size.height,
                                  following: $nearLatest, scroll: scroll)
                }
                .coordinateSpace(name: "chatViewport")
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.lines.last?.id) { _, _ in
                    if model.lines.last?.fromParent == true { nearLatest = true }
                    if nearLatest { scroll.scrollTo("thread-end") }
                }
            }
        }
    }

    private func showsTime(_ index: Int) -> Bool {
        index == 0 || model.lines[index].at - model.lines[index - 1].at > 300_000
    }

    private func timeLabel(_ at: Int64) -> some View {
        Text(chatTime(at: at))
            .font(.system(size: bodySize * 0.75))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
    }

    private var composer: some View {
        VStack(spacing: 0) {
            Divider()
            if !largeText, let error = media.error {
                Text(error).font(.footnote).foregroundStyle(FamilyDesign.danger).padding(.horizontal, 12)
            }
            if selection != nil { PhotoLoading { selection = nil } }
            HStack(spacing: 12) {
                if media.recording {
                    Button { media.cancelRecording() } label: {
                        Label("取消录音", image: "LuX")
                    }
                    Button {
                        if let attachment = media.finishRecording() { sendAttachment(attachment) }
                    } label: { Label("发送语音", image: "LuSend") }
                } else {
                    Button { Task { await media.startRecording() } } label: {
                        Label(media.startingRecording ? String(localized: "正在开始录音") : String(localized: "录音"), image: "LuMic")
                    }
                    .accessibilityIdentifier("record-message")
                    .disabled(media.startingRecording)
                    PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                        Label("照片", image: "FamilyPicture")
                    }
                }
                Spacer()
            }
            .labelStyle(.iconOnly).buttonStyle(AccessibleMediaButton())
            .font(.body)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            HStack(alignment: .bottom, spacing: 8) {
                TextField("写消息", text: $draft, axis: .vertical)
                    .lineLimit(1...(largeText ? 2 : 4))
                    .padding(.horizontal, 12)
                    .padding(.vertical, largeText ? 4 : 13)
                    .frame(minHeight: 60)
                    .background(FamilyDesign.surface, in: RoundedRectangle(cornerRadius: 14))
                    .focused($typing)
                    .accessibilityLabel("消息")
                    .accessibilityIdentifier("parent-draft")
                    .tint(FamilyDesign.text)
                if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        typing = false
                        model.send(draft)
                        draft = ""
                    } label: {
                        Group {
                            if largeText { Image("LuArrowUp").font(.system(size: 24, weight: .bold)) }
                            else { Text("发送") }
                        }
                            .accessibilityLabel("发送")
                            .foregroundStyle(FamilyDesign.ink)
                            .frame(minWidth: largeText ? 52 : 88, minHeight: 48)
                            .background(FamilyDesign.green, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("send-message")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(FamilyDesign.well)
    }

    private func sendAttachment(_ attachment: ChatAttachment) {
        typing = false
        model.send(attachment.prompt, attachment: attachment)
    }
}

struct AccessibleMediaButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(minWidth: 36, minHeight: 36)
            .background(FamilyDesign.surface, in: Capsule())
            .frame(minWidth: 48, minHeight: 48).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct FamilyPasteControl: UIViewRepresentable {
    let identifier: String
    var onPaste: (String, Int) -> Void
    var onFailure: () -> Void

    func makeCoordinator() -> Recipient { Recipient(onPaste: onPaste, onFailure: onFailure) }

    func makeUIView(context: Context) -> UIPasteControl {
        let configuration = UIPasteControl.Configuration()
        configuration.displayMode = .labelOnly
        configuration.cornerStyle = .capsule
        configuration.baseBackgroundColor = UIColor(FamilyDesign.text)
        configuration.baseForegroundColor = UIColor(FamilyDesign.primaryLabel)
        let control = UIPasteControl(configuration: configuration)
        control.target = context.coordinator
        control.accessibilityIdentifier = identifier
        return control
    }

    func updateUIView(_ uiView: UIPasteControl, context: Context) {
        context.coordinator.onPaste = onPaste
        context.coordinator.onFailure = onFailure
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPasteControl, context: Context) -> CGSize? {
        // Keep the system paste action and allow its localized label to grow with Larger Text.
        let intrinsic = uiView.intrinsicContentSize
        let width = proposal.width ?? 240
        let line = UIFont.preferredFont(forTextStyle: .body, compatibleWith: uiView.traitCollection).lineHeight
        let height = proposal.height ?? 0
        return CGSize(width: width.isFinite ? width : max(240, intrinsic.width),
                      height: max(48, ceil(line) + 24, intrinsic.height, height.isFinite ? height : 0))
    }

    final class Recipient: UIResponder {
        var onPaste: (String, Int) -> Void
        var onFailure: () -> Void

        init(onPaste: @escaping (String, Int) -> Void, onFailure: @escaping () -> Void) {
            self.onPaste = onPaste
            self.onFailure = onFailure
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
            itemProviders.contains { $0.canLoadObject(ofClass: NSString.self) }
        }

        override func paste(itemProviders: [NSItemProvider]) {
            guard let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
            let change = UIPasteboard.general.changeCount
            provider.loadObject(ofClass: NSString.self) { object, _ in
                DispatchQueue.main.async {
                    if let text = object as? String { self.onPaste(text, change) }
                    else { self.onFailure() }
                }
            }
        }
    }
}

private struct MessageRow: View {
    let line: Line
    let showAI: Bool
    let agentName: String
    let retry: () -> Void
    let play: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    private var largeText: Bool { typeSize.isAccessibilitySize }
    @ScaledMetric private var bodySize: CGFloat = 16

    var body: some View {
        VStack(spacing: 8) {
            if !line.fromParent {
                Text(line.childSequence == nil ? String(localized: "\(agentName) · AI 代答") : String(localized: "\(agentName) · 本人"))
                    .font(.body.weight(.medium))
                    .foregroundStyle(line.childSequence == nil ? FamilyDesign.muted : FamilyDesign.success)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, largeText ? 12 : 60)
                    .accessibilityHidden(true)
            }
            HStack(alignment: .top, spacing: 0) {
                if line.fromParent { Spacer(minLength: 0) }
                if !largeText && !line.fromParent { avatar.padding(.trailing, 8) }
                HStack(spacing: 0) {
                    bubble
                        .modifier(FamilyMessageType())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(line.fromParent ? FamilyDesign.ink : FamilyDesign.text)
                        .background(bubbleColor, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel(String(localized: "\(sender)：\(spokenContent)"))
                        .accessibilityIdentifier(line.fromParent ? "parent-message" : (line.childSequence == nil ? "ai-reply" : "child-reply"))
                }
                .frame(maxWidth: largeText ? .infinity : (line.fromParent ? 330 : 270),
                       alignment: line.fromParent ? .trailing : .leading)
                .layoutPriority(largeText ? 1 : -1)
                if !largeText && line.fromParent { avatar.padding(.leading, 8) }
                if !line.fromParent { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 12)
            if line.fromParent && line.delivery != .done {
                deliveryMark.frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 12)
            }
            if line.delivery == .failed {
                Text(!showAI || line.failure == .notSent ? String(localized: "消息未发送。")
                     : line.failure == .insufficientCredits
                     ? String(localized: "AI 服务余额不足，暂时无法代答。请联系孩子检查余额，或等孩子本人回复。")
                     : NSLocalizedString(agentFailed, comment: ""))
                    .font(.system(size: bodySize * 0.75))
                    .foregroundStyle(FamilyDesign.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12).background(FamilyDesign.dangerSoft, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 12)
                if !showAI || line.failure != .insufficientCredits {
                    Button("重试", action: retry).frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder private var bubble: some View {
        if case .photo(let data) = line.attachment, let image = UIImage(data: data) {
            Button(action: play) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 230)
            }
            .buttonStyle(.plain).accessibilityHint("查看照片")
        } else if case .voice(_, let seconds) = line.attachment {
            Button(action: play) { Label(String(localized: "\(seconds) 秒"), image: "LuPlay") }
                .buttonStyle(.plain).accessibilityHint("播放或停止语音")
        } else if !line.fromParent {
            Button(action: play) { Text(ChatAttachment.localizedText(line.text)).multilineTextAlignment(.leading) }
                .buttonStyle(.plain).accessibilityHint("朗读或停止")
        } else {
            Text(ChatAttachment.localizedText(line.text))
        }
    }

    private var spokenContent: String {
        if case .photo = line.attachment { return String(localized: "照片") }
        if case .voice(_, let seconds) = line.attachment { return String(localized: "\(seconds) 秒") }
        return ChatAttachment.localizedText(line.text, photoPrompt: String(localized: "照片"))
    }

    private var sender: String {
        if line.fromParent { return String(localized: "我") }
        return line.childSequence == nil ? String(localized: "\(agentName)，AI 代答") : String(localized: "\(agentName)，本人")
    }

    private var bubbleColor: Color {
        if line.fromParent { return FamilyDesign.green }
        return FamilyDesign.surface
    }

    private var avatar: some View {
        Group {
            if line.fromParent {
                Image("avatar_parent").resizable()
            } else {
                Text(String(agentName.prefix(1)))
                    .font(.system(size: bodySize, weight: .semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(FamilyDesign.surface)
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    @ViewBuilder private var deliveryMark: some View {
        if line.delivery == .queued || line.delivery == .sent {
            HStack {
                ProgressView().accessibilityHidden(true)
                Text(line.delivery == .queued ? String(localized: "待发送") : String(localized: "等回复"))
                    .font(.caption).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .foregroundStyle(FamilyDesign.muted)
                    .accessibilityIdentifier("parent-delivery")
            }
        }
    }
}

struct PhotoLoading: View {
    let cancel: () -> Void
    var body: some View {
        HStack {
            ProgressView()
            Text("正在读取照片…").font(.callout)
            Button("取消", action: cancel).frame(minHeight: 44)
                .accessibilityIdentifier("cancel-photo-load")
        }
    }
}

enum AudioSessionGate {
    struct Timeout: Error {}
    enum Failure: Error, Equatable { case noInput, prepare, start, stalled }
    private static let queue = DispatchQueue(label: "Whatcha.recording", qos: .userInitiated)

    // A blocking audio driver cannot be cancelled by a task group. The first
    // result wins. A late recorder is still owned and cleaned up by the worker.
    private final class Response<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>, timeout: Duration) {
            self.continuation = continuation
            Task.detached { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finish(.failure(Timeout()))
            }
        }

        @discardableResult
        func finish(_ result: Result<T, Error>) -> Bool {
            lock.lock()
            guard let target = continuation else { lock.unlock(); return false }
            continuation = nil
            lock.unlock()
            target.resume(with: result)
            return true
        }

        var expired: Bool {
            lock.lock()
            defer { lock.unlock() }
            return continuation == nil
        }
    }

    static func withTimeout<T: Sendable>(
        _ timeout: Duration,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let response = Response(continuation, timeout: timeout)
            Task.detached {
                do { response.finish(.success(try await operation())) }
                catch { response.finish(.failure(error)) }
            }
        }
    }

    static func validateInput(available: Bool, inputs: Int, sampleRate: Double) throws {
        guard available, inputs > 0, sampleRate.isFinite, sampleRate > 0 else { throw Failure.noInput }
    }

    private struct RecorderBox: @unchecked Sendable {
        let recorder: AVAudioRecorder
    }

    // The driver can spend several seconds opening the route. Once record()
    // returns, give the input clock its own shorter deadline on the audio queue.
    static func waitForInputClock(timeout: Duration = .seconds(3),
                                  expired: () -> Bool, progress: () -> TimeInterval?) throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !expired() {
            guard let elapsed = progress(), elapsed.isFinite else { throw Failure.stalled }
            if elapsed >= 0.1 { return }
            guard clock.now < deadline else { throw Failure.stalled }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw Timeout()
    }

    static func startRecorder(at url: URL, timeout: Duration = .seconds(8)) async throws -> AVAudioRecorder {
        let box: RecorderBox = try await withCheckedThrowingContinuation { continuation in
            let response = Response(continuation, timeout: timeout)
            queue.async {
                guard !response.expired else { return }
                let session = AVAudioSession.sharedInstance()
                var stage = "category"
                var pending: AVAudioRecorder?
                do {
                    try session.setCategory(.playAndRecord, mode: .default, options: .defaultToSpeaker)
                    stage = "activation"
                    try session.setActive(true)
                    stage = "input"
                    // Allow a newly activated route to settle after the permission sheet.
                    for _ in 0..<6 {
                        if response.expired { throw Timeout() }
                        if session.isInputAvailable && !session.currentRoute.inputs.isEmpty && session.sampleRate > 0 { break }
                        Thread.sleep(forTimeInterval: 0.05)
                    }
                    let rate = session.sampleRate
                    try validateInput(available: session.isInputAvailable,
                                      inputs: session.currentRoute.inputs.count, sampleRate: rate)
                    guard !response.expired else { throw Timeout() }
                    // Use the active hardware clock instead of forcing a 16 kHz input conversion.
                    stage = "encoder"
                    let recorder = try AVAudioRecorder(url: url, settings: [
                        AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 64_000
                    ])
                    pending = recorder
                    guard recorder.prepareToRecord() else { throw Failure.prepare }
                    guard !response.expired else { throw Timeout() }
                    stage = "record"
                    guard recorder.record(forDuration: 30) else { throw Failure.start }
                    // A successful record() alone can leave a zero-length simulator file.
                    stage = "clock"
                    try waitForInputClock(expired: { response.expired }) {
                        recorder.isRecording ? recorder.currentTime : nil
                    }
                    if response.finish(.success(RecorderBox(recorder: recorder))) { return }
                } catch {
                    response.finish(.failure(error))
                    #if DEBUG
                    let reason = error as NSError
                    NSLog("Whatcha microphone %@ failed (%@ %ld)", stage, reason.domain, reason.code)
                    #endif
                }
                pending?.stop()
                try? FileManager.default.removeItem(at: url)
                deactivate()
            }
        }
        return box.recorder
    }

    private static func deactivate() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.playback, mode: .default)
    }

    static func release() {
        queue.async { deactivate() }
    }
}

@MainActor
final class ChatMedia: ObservableObject {
    @Published private(set) var recording = false
    @Published private(set) var startingRecording = false
    @Published var error: String?
    private var recorder: AVAudioRecorder?
    private var audioPlayer: AVAudioPlayer?
    private let synthesizer = AVSpeechSynthesizer()
    private var playingID: UUID?
    private var started = Date()

    private var startID: UUID?

    func startRecording() async {
        guard !recording, !startingRecording else { return }
        let id = UUID()
        startID = id
        startingRecording = true
        defer { startingRecording = false; startID = nil }
        error = nil
        #if DEBUG
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-uitest-stalled-microphone") {
            do {
                try await AudioSessionGate.withTimeout(.seconds(2)) {
                    try AudioSessionGate.waitForInputClock(timeout: .milliseconds(300), expired: { false }) { 0 }
                }
            } catch {
                if startID == id { showFailure(error) }
            }
            return
        }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-uitest-no-microphone") {
            showFailure(AudioSessionGate.Failure.noInput)
            return
        }
        #endif
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard startID == id else { return }
        guard allowed else {
            error = String(localized: "无法录音。请在设置中允许「在干嘛」使用麦克风。")
            return
        }
        stopPlayback()
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        do {
            let newRecorder = try await AudioSessionGate.startRecorder(at: url)
            recorder = newRecorder
            guard startID == id else { cancelRecording(); return }
            started = Date()
            recording = true
        } catch {
            if startID == id { showFailure(error) }
        }
    }

    private func showFailure(_ failure: Error) {
        switch failure {
        case AudioSessionGate.Failure.noInput:
            error = String(localized: "没有可用的麦克风，请检查音频输入。")
        case is AudioSessionGate.Timeout, AudioSessionGate.Failure.stalled:
            #if targetEnvironment(simulator)
            error = String(localized: "模拟器未收到音频，请检查 Mac 的麦克风权限和输入设备。")
            #else
            error = String(localized: "麦克风没有响应，请检查音频输入后重试。")
            #endif
        default:
            error = String(localized: "录音未开始，请重试。")
        }
    }

    func finishRecording() -> ChatAttachment? {
        guard let recorder else { return nil }
        let duration = min(30, Date().timeIntervalSince(started))
        stopRecording()
        defer { try? FileManager.default.removeItem(at: recorder.url) }
        guard duration >= 1, let data = try? Data(contentsOf: recorder.url), !data.isEmpty else {
            error = String(localized: "录音太短或无法读取，请再录一次。")
            return nil
        }
        return .voice(data, seconds: Int(duration.rounded()))
    }

    func cancelRecording() {
        startID = nil
        guard let recorder else { return }
        stopRecording()
        try? FileManager.default.removeItem(at: recorder.url)
    }

    private func stopRecording() {
        recorder?.stop()
        recorder = nil
        recording = false
        AudioSessionGate.release()
    }

    func play(_ line: Line) {
        guard !recording else { return }
        error = nil
        let tapStops = playingID == line.id && (synthesizer.isSpeaking || audioPlayer?.isPlaying == true)
        stopPlayback()
        guard !tapStops else { return }
        playingID = line.id
        if case .voice(let data, _) = line.attachment {
            do {
                audioPlayer = try AVAudioPlayer(data: data)
                audioPlayer?.play()
            } catch {
                self.error = String(localized: "无法播放这条语音。")
            }
        } else {
            let utterance = AVSpeechUtterance(string: ChatAttachment.localizedText(line.text))
            utterance.voice = AVSpeechSynthesisVoice(language: Bundle.main.preferredLocalizations.first == "en" ? "en-US" : "zh-CN")
            synthesizer.speak(utterance)
        }
    }

    private func stopPlayback() {
        audioPlayer?.stop()
        synthesizer.stopSpeaking(at: .immediate)
        playingID = nil
    }

    // Keep image decoding and JPEG compression off the UI executor. The
    // picker hands over its current format without an extra conversion.
    nonisolated static func loadPhoto(_ item: PhotosPickerItem) async throws -> Data {
        guard let data = try await item.loadTransferable(type: Data.self) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try Task.checkCancellation()
        guard let jpeg = photo(data) else { throw CocoaError(.fileReadCorruptFile) }
        return jpeg
    }

    nonisolated static func photo(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_000
              ] as CFDictionary),
              let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.7), jpeg.count < 512_000 else {
            return nil
        }
        return jpeg
    }
}

// Same day periods and date wording as Android; local time, milliseconds in history.
private func chatTime(at: Int64) -> String {
    let date = Date(timeIntervalSince1970: Double(at) / 1000)
    let calendar = Calendar.current
    if Bundle.main.preferredLocalizations.first == "en" {
        return date.formatted(date: calendar.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
    let hour = calendar.component(.hour, from: date)
    let part: String
    switch hour {
    case 0...5: part = "凌晨"
    case 6...11: part = "上午"
    case 12: part = "中午"
    case 13...17: part = "下午"
    default: part = "晚上"
    }
    let minute = calendar.component(.minute, from: date)
    let clock = "\(part) \(hour > 12 ? hour - 12 : hour):\(String(format: "%02d", minute))"
    if calendar.isDateInToday(date) { return clock }
    return "\(calendar.component(.month, from: date))月\(calendar.component(.day, from: date))日 " + clock
}
