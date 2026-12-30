import CryptoKit
import SwiftUI
import PhotosUI
import WhatchaCore

struct FamilyConversationScreen: View {
    @EnvironmentObject private var storefront: FamilyStorefront
    let connection: FamilyConnection
    let conversation: FamilyConversation
    let onRead: (FamilyConversation.Message) -> Void
    let onDirect: (String, FamilyMember.Direct) -> Void
    @StateObject private var media = ChatMedia()
    @State private var selection: PhotosPickerItem?
    @State private var previewID = UUID()
    @State private var attachment: FamilyMedia?
    @State private var manual: [ChildMessage] = []
    @State private var hostMessages: [FamilyConversation.Message]?
    @State private var acknowledged: [DisplayMessage] = []
    @State private var draft = ""
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var typing: Bool
    @State private var readingLatest = true
    @State private var loading = false
    @State private var loadError = false
    @State private var pending: Outgoing?
    @State private var busy = false
    @State private var error: String?

    private struct Outgoing: Codable {
        var id = UUID().uuidString.lowercased()
        let parent: String
        let text: String
        var media: FamilyMedia?
    }

    private struct DisplayMessage: Identifiable {
        let id: String
        let sender: String
        let text: String
        let at: Int64?
        var photo: FamilyConversation.Message?
        var voice: FamilyConversation.Message?
        var direct: FamilyMedia?
        var isMine: Bool { !id.hasPrefix("host-") }
    }

    private var messages: [DisplayMessage] {
        let host = (hostMessages ?? conversation.messages).filter { storefront.policy == .ai || $0.sender == "user" }.map {
            DisplayMessage(id: "host-\($0.sessionID ?? conversation.id)-\($0.id)", sender: $0.sender == "user" ? conversation.label : String(localized: "AI 代答"),
                           text: $0.text, at: $0.at, photo: $0.hasPhoto == true ? $0 : nil,
                           voice: $0.hasVoice == true ? $0 : nil)
        }
        let sent = manual.map {
            DisplayMessage(id: $0.id.uuidString.lowercased(), sender: String(localized: "我"), text: $0.text, at: $0.at, direct: $0.media)
        }
        let saved = Set(sent.map(\.id))
        let direct = (sent + acknowledged.filter { !saved.contains($0.id) }).sorted {
            ($0.at ?? 0) < ($1.at ?? 0)
        }
        var ordered: [DisplayMessage] = []
        var next = 0
        for message in host {
            if let at = message.at {
                while next < direct.count, let earlier = direct[next].at, earlier < at {
                    ordered.append(direct[next])
                    next += 1
                }
            }
            ordered.append(message)
        }
        return ordered + direct.dropFirst(next)
    }

    var body: some View {
        let timeline = messages
        let visibleParent = readingLatest && scenePhase == .active
            ? FamilyConversation.lastParent(in: hostMessages ?? conversation.messages) : nil
        VStack(spacing: 0) {
            if loadError {
                Button("消息更新失败，点此重试") { Task { await refresh() } }
                    .foregroundStyle(FamilyDesign.danger)
                    .padding(12)
            }
            GeometryReader { bounds in
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            if timeline.isEmpty && !loading && !loadError {
                                Text(String(localized: "给\(conversation.label)发第一条消息吧"))
                                    .foregroundStyle(FamilyDesign.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 32)
                            }
                            ForEach(timeline) { message in row(message) }
                            Color.clear.frame(height: 1).id("thread-end")
                        }
                        .padding(16)
                        .followLatest(in: "thread", height: bounds.size.height,
                                      following: $readingLatest, scroll: scroll)
                    }
                    .coordinateSpace(name: "thread")
                    .scrollDismissesKeyboard(.interactively)
                    .refreshable { await refresh() }
                    .onChange(of: timeline.last?.id) { _, _ in
                        if timeline.last?.isMine == true { readingLatest = true }
                        if readingLatest { scroll.scrollTo("thread-end") }
                    }
                }
            }
            if let parent = conversation.parent {
                composer(parent: parent)
            }
        }
        .background(FamilyDesign.paper.ignoresSafeArea())
        .navigationTitle(conversation.label)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: visibleParent) {
            guard let visibleParent else { return }
            // Do not mark a background refresh or a glance during navigation.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            guard !Task.isCancelled else { return }
            onRead(visibleParent)
        }
        .onDisappear { media.cancelRecording() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background || (phase != .active && media.recording) { media.cancelRecording() }
        }
        .task(id: selection) {
            guard let selection else { return }
            do {
                let jpeg = try await ChatMedia.loadPhoto(selection)
                guard !Task.isCancelled, self.selection == selection else { return }
                attachment = FamilyMedia(.photo(jpeg))
                media.error = nil
            } catch {
                if Task.isCancelled { return }
                media.error = String(localized: "无法读取这张照片，请重新选择。")
            }
            self.selection = nil
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                if !busy { await refresh() }
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
            }
        }
        .task {
            if draft.isEmpty, let path = try? pendingURL(),
               let data = try? Data(contentsOf: path),
               let restored = try? JSONDecoder().decode(Outgoing.self, from: data) {
                pending = restored
                attachment = restored.media
                draft = restored.media == nil ? restored.text : ""
            }
        }
    }

    private var text: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    @ViewBuilder private var controls: some View {
        if let attachment {
            HStack {
                directMedia(attachment, id: previewID.uuidString)
                    .frame(maxHeight: 100)
                Button("取消") {
                    if pending?.media == attachment {
                        if let url = try? pendingURL() { try? FileManager.default.removeItem(at: url) }
                        pending = nil
                    }
                    self.attachment = nil
                    error = nil
                }
                .frame(minHeight: 44)
            }
        } else if selection != nil {
            PhotoLoading { selection = nil }
        } else {
            HStack(spacing: 12) {
                if media.recording {
                    Button { media.cancelRecording() } label: { Label("取消录音", image: "LuX") }
                    Button {
                        if let voice = media.finishRecording() { attachment = FamilyMedia(voice) }
                    } label: { Label("发送语音", image: "LuSend") }
                } else {
                    Button {
                        typing = false
                        Task { await media.startRecording() }
                    } label: { Label("录音", image: "LuMic") }
                    .accessibilityIdentifier("record-message")
                    PhotosPicker(selection: $selection, matching: .images, preferredItemEncoding: .current) {
                        Label("照片", image: "FamilyPicture")
                    }
                }
            }
            .disabled(media.startingRecording || !text.isEmpty)
            .labelStyle(.iconOnly).buttonStyle(AccessibleMediaButton())
        }
    }

    private func composer(parent: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            controls.disabled(busy)
            if let error = self.error ?? media.error { Text(error).font(.callout).foregroundStyle(FamilyDesign.danger) }
            if text.count > 2000 {
                Text("消息超过 2000 字，请分开发送。").font(.callout).foregroundStyle(FamilyDesign.danger)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(String(localized: "写消息"), text: $draft, axis: .vertical)
                    .lineLimit(1...(typeSize.isAccessibilitySize ? 2 : 4))
                    .accessibilityIdentifier("child-draft")
                    .focused($typing)
                    .padding(.leading, 12)
                    .padding(.vertical, 12)
                    .disabled(busy || media.recording || media.startingRecording || selection != nil || attachment != nil)
                Button {
                    typing = false
                    readingLatest = true
                    Task { await send(parent: parent) }
                } label: {
                    if typeSize.isAccessibilitySize { Image("LuArrowUp") }
                    else { Text(busy ? String(localized: "发送中…") : String(localized: "发送")) }
                }
                    .accessibilityLabel("发送")
                    .accessibilityIdentifier("send-message")
                    .buttonStyle(FamilyAction(.confirm, height: 48))
                    .fixedSize()
                    .disabled(busy || (attachment == nil && !(1...2000).contains(text.count)))
            }
            .padding(6)
            .background(FamilyDesign.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(typing ? FamilyDesign.text : FamilyDesign.border)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func directMedia(_ item: FamilyMedia, id: String) -> some View {
        if item.kind == .photo, let image = UIImage(data: item.data) {
            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 14)).accessibilityLabel("照片")
        } else if item.kind == .voice {
            Button {
                var line = Line(fromParent: false, text: "", at: 0, attachment: item.attachment)
                if let uuid = UUID(uuidString: id) { line.id = uuid }
                media.play(line)
            } label: {
                Label(String(localized: "\(item.seconds ?? 0) 秒"), image: "LuPlay")
            }.frame(minHeight: 48)
        }
    }

    private func row(_ message: DisplayMessage) -> some View {
        VStack(alignment: message.isMine ? .trailing : .leading, spacing: 6) {
            Text(message.sender).font(.subheadline.weight(.medium))
                .foregroundStyle(FamilyDesign.muted)
            if let photo = message.photo {
                FamilyPhoto(connection: connection, query: photo.mediaQuery(in: conversation.id))
                    .id(photo.mediaID ?? message.id)
            }
            if let voice = message.voice {
                FamilyVoice(connection: connection, query: voice.mediaQuery(in: conversation.id), media: media)
                    .id(voice.mediaID ?? message.id)
            }
            if let direct = message.direct { directMedia(direct, id: message.id) }
            if message.direct == nil && message.voice == nil && !message.text.isEmpty && !(message.photo != nil && ChatAttachment.isPhotoPrompt(message.text)) {
                Text(ChatAttachment.localizedText(message.text))
                    .modifier(FamilyMessageType())
                    .foregroundStyle(message.isMine ? FamilyDesign.ink : FamilyDesign.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(message.isMine ? FamilyDesign.green : FamilyDesign.surface,
                                in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(FamilyDesign.border) }
            }
        }
        .padding(message.isMine ? .leading : .trailing, 32)
        .frame(maxWidth: .infinity, alignment: message.isMine ? .trailing : .leading)
    }

    private func refresh() async {
        guard !loading, let parent = conversation.parent else { return }
        loading = true
        defer { loading = false }
        do {
            let latest: FamilyOverview = try await connection.request("family")
            guard !Task.isCancelled else { return }
            hostMessages = latest.threads.first { $0.parent == parent }?.messages ?? []
            loadError = false
        } catch {
            if Task.isCancelled { return }
            loadError = true
        }
        do {
            var received = manual
            var after = received.last?.sequence ?? 0
            while !Task.isCancelled {
                let page: ChildMessagePage = try await connection.request("family/sent-messages", query: [
                    .init(name: "parent", value: parent), .init(name: "after", value: String(after))
                ])
                received += page.messages
                guard page.messages.count == 100 || page.messages.contains(where: { $0.media != nil }),
                      let next = page.messages.last?.sequence, next > after else { break }
                after = next
            }
            if !Task.isCancelled {
                manual = received
                let delivered = Set(received.map { $0.id.uuidString.lowercased() })
                acknowledged.removeAll { delivered.contains($0.id) }
                // A refresh started before a send can still end with the previous photo.
                if acknowledged.isEmpty, let last = received.last {
                    onDirect(parent, .init(text: last.text, at: last.at))
                }
            }
        } catch {
            if !Task.isCancelled { loadError = true }
        }
    }

    private func pendingURL() throws -> URL {
        guard let parent = conversation.parent else { throw URLError(.badURL) }
        let path = URL.applicationSupportDirectory.appending(path: "FamilyOutbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let scope = "\(connection.url.absoluteString)\n\(connection.token)\n\(parent)"
        let identifier = SHA256.hash(data: Data(scope.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return path.appending(path: identifier)
    }

    private func send(parent: String) async {
        struct Receipt: Decodable { let id: String }
        guard !busy else { return }
        let content = attachment.map { $0.kind == .photo ? String(localized: "照片") : String(localized: "语音消息") } ?? text
        guard !content.isEmpty else { return }
        let outgoing = pending.flatMap { $0.text == content && $0.media == attachment ? $0 : nil }
            ?? Outgoing(parent: parent, text: content, media: attachment)
        pending = outgoing
        busy = true
        defer { busy = false }
        do {
            let path = try pendingURL()
            let body = try JSONEncoder().encode(outgoing)
            try body.write(to: path, options: [.atomic, .completeFileProtection])
            let receipt: Receipt = try await connection.request(outgoing.media == nil ? "family/child-messages" : "family/child-media", body: body)
            guard receipt.id == outgoing.id else { throw URLError(.badServerResponse) }
            if !acknowledged.contains(where: { $0.id == receipt.id }) {
                acknowledged.append(DisplayMessage(id: receipt.id, sender: String(localized: "我"), text: outgoing.text,
                                                    at: Int64(Date().timeIntervalSince1970 * 1000), direct: outgoing.media))
            }
            onDirect(parent, .init(text: outgoing.text, at: Int64(Date().timeIntervalSince1970 * 1000)))
            try? FileManager.default.removeItem(at: path)
            draft = ""
            attachment = nil
            typing = false
            pending = nil
            error = nil
            await refresh()
        } catch {
            self.error = String(localized: "未能确认发送，请点「发送」重试。")
        }
    }
}

private struct FamilyPhoto: View {
    struct Response: Decodable { let photo: Data }
    let connection: FamilyConnection
    let query: [URLQueryItem]
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: 280, maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .accessibilityLabel("照片")
                    .accessibilityIdentifier("family-photo")
            } else if failed {
                Button("照片加载失败，点此重试") { attempt += 1 }
                    .frame(minHeight: 44)
            } else {
                ProgressView().frame(height: 100)
            }
        }
        .task(id: attempt) {
            guard image == nil else { return }
            failed = false
            do {
                let response: Response = try await connection.request("family/photo", query: query)
                guard let photo = UIImage(data: response.photo) else { throw URLError(.cannotDecodeContentData) }
                image = photo
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct FamilyVoice: View {
    struct Response: Decodable { let voice: Data }
    let connection: FamilyConnection
    let query: [URLQueryItem]
    @ObservedObject var media: ChatMedia
    @State private var line: Line?
    @State private var loading = false

    var body: some View {
        Button {
            if let line {
                media.play(line)
            } else {
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        let response: Response = try await connection.request("family/voice", query: query)
                        let clip = Line(fromParent: true, text: "", at: 0,
                                        attachment: .voice(response.voice, seconds: 0))
                        line = clip
                        media.play(clip)
                    } catch {
                        media.error = String(localized: "无法播放这条语音。")
                    }
                }
            }
        } label: {
            if loading { ProgressView() }
            else { Label("播放或停止语音", image: "LuPlay") }
        }.disabled(loading).frame(minHeight: 48)
    }
}
