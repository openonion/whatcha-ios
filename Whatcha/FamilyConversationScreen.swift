import CryptoKit
import SwiftUI
import WhatchaCore

struct FamilyConversationScreen: View {
    let connection: FamilyConnection
    let conversation: FamilyConversation
    let onDirect: (String, FamilyMember.Direct) -> Void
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
    }

    private struct DisplayMessage: Identifiable {
        let id: String
        let sender: String
        let text: String
        let at: Int64?
        var photo: FamilyConversation.Message?
        var isMine: Bool { !id.hasPrefix("host-") }
    }

    private var messages: [DisplayMessage] {
        let host = (hostMessages ?? conversation.messages).map {
            DisplayMessage(id: "host-\($0.sessionID ?? conversation.id)-\($0.id)", sender: $0.sender == "user" ? conversation.label : String(localized: "AI 代答"),
                           text: $0.text, at: $0.at, photo: $0.hasPhoto == true ? $0 : nil)
        }
        let sent = manual.map {
            DisplayMessage(id: $0.id.uuidString.lowercased(), sender: String(localized: "我"), text: $0.text, at: $0.at)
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
                draft = restored.text
            }
        }
    }

    private var text: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func composer(parent: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error { Text(error).font(.callout).foregroundStyle(FamilyDesign.danger) }
            if text.count > 2000 {
                Text("消息超过 2000 字，请分开发送。").font(.callout).foregroundStyle(FamilyDesign.danger)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(String(localized: "写消息"), text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("child-draft")
                    .focused($typing)
                    .padding(.leading, 12)
                    .padding(.vertical, 12)
                    .disabled(busy)
                Button { Task { await send(parent: parent) } } label: {
                    if typeSize.isAccessibilitySize { Image("LuArrowUp") }
                    else { Text(busy ? String(localized: "发送中…") : String(localized: "发送")) }
                }
                    .accessibilityLabel("发送")
                    .accessibilityIdentifier("send-message")
                    .buttonStyle(FamilyAction(.confirm, height: 48))
                    .fixedSize()
                    .disabled(busy || !(1...2000).contains(text.count))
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

    private func row(_ message: DisplayMessage) -> some View {
        VStack(alignment: message.isMine ? .trailing : .leading, spacing: 6) {
            Text(message.sender).font(.subheadline.weight(.medium))
                .foregroundStyle(FamilyDesign.muted)
            if let photo = message.photo {
                FamilyPhoto(connection: connection, session: photo.sessionID ?? conversation.id, message: photo.id)
            }
            if !message.text.isEmpty && !(message.photo != nil && message.text == "[照片]") {
                Text(message.text)
                    .foregroundStyle(message.isMine ? FamilyDesign.primaryLabel : FamilyDesign.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(message.isMine ? FamilyDesign.text : FamilyDesign.surface,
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
            var received: [ChildMessage] = []
            var after: Int64 = 0
            while !Task.isCancelled {
                let page: ChildMessagePage = try await connection.request("family/sent-messages", query: [
                    .init(name: "parent", value: parent), .init(name: "after", value: String(after))
                ])
                received += page.messages
                guard page.messages.count == 100, let next = page.messages.last?.sequence, next > after else { break }
                after = next
            }
            if !Task.isCancelled {
                manual = received
                if let last = received.last { onDirect(parent, .init(text: last.text, at: last.at)) }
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
        let outgoing = pending.flatMap { $0.text == text ? $0 : nil } ?? Outgoing(parent: parent, text: text)
        pending = outgoing
        busy = true
        defer { busy = false }
        do {
            let path = try pendingURL()
            let body = try JSONEncoder().encode(outgoing)
            try body.write(to: path, options: [.atomic, .completeFileProtection])
            let receipt: Receipt = try await connection.request("family/child-messages", body: body)
            guard receipt.id == outgoing.id else { throw URLError(.badServerResponse) }
            if !acknowledged.contains(where: { $0.id == receipt.id }) {
                acknowledged.append(DisplayMessage(id: receipt.id, sender: String(localized: "我"), text: outgoing.text,
                                                    at: Int64(Date().timeIntervalSince1970 * 1000)))
            }
            onDirect(parent, .init(text: outgoing.text, at: Int64(Date().timeIntervalSince1970 * 1000)))
            try? FileManager.default.removeItem(at: path)
            draft = ""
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
    let session: String
    let message: String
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
                let response: Response = try await connection.request("family/photo", query: [
                    .init(name: "session", value: session), .init(name: "id", value: message)
                ])
                guard let photo = UIImage(data: response.photo) else { throw URLError(.cannotDecodeContentData) }
                image = photo
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
