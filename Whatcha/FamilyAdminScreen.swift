import CryptoKit
import SwiftUI
import UserNotifications
import WhatchaCore

/// Track only user-initiated pastes. Never inspect the clipboard while typing
/// or clear a newer copy made while the family service was connecting.
@MainActor enum ManagementPaste {
    static func clear(_ board: UIPasteboard, ifUnchanged revision: Int?) {
        guard let revision, board.changeCount == revision else { return }
        board.items = []
    }

    static func acceptsName(_ name: String, token: String) -> Bool {
        !name.contains(token) && !name.contains("管理口令") && !name.contains("家庭服务：")
            && !name.contains(where: { $0.isNewline })
    }
}

private struct ManagementTokenField: UIViewRepresentable {
    @Binding var token: String
    @Binding var revision: Int?

    final class Field: UITextField {
        var update: ((String, Int?) -> Void)?
        override func paste(_ sender: Any?) {
            let board = UIPasteboard.general
            let change = board.changeCount
            guard let text = board.string else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Complete invites must use their own origin via the main Paste button.
            guard !value.isEmpty, !value.contains(where: { $0.isNewline }), !value.contains("管理口令") else { return }
            self.text = value
            update?(value, change)
        }
        @objc func edited() { update?(text ?? "", nil) }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.isSecureTextEntry = true
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.accessibilityLabel = String(localized: "管理员口令")
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(field, action: #selector(Field.edited), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        if field.text != token { field.text = token }
        field.update = { text, change in token = text; revision = change }
    }
}

private struct InstallGuide: View {
    @State private var copied = false
    private static let guide = Bundle.main.preferredLocalizations.first == "en" ? "INSTALL.en" : "INSTALL"
    private static let page = URL(string: "https://github.com/openonion/whatcha-ios/blob/main/Whatcha/\(guide).md")!
    static let prompt: String? = {
        guard let url = Bundle.main.url(forResource: guide, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8),
              let start = text.range(of: "```text\n"),
              let end = text.range(of: "\n```", range: start.upperBound..<text.endIndex)
        else { return nil }
        return String(text[start.upperBound..<end.lowerBound])
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHeading(number: 1, title: String(localized: "在电脑上安装"))
            Text("把提示词发给电脑上的 Codex 或 Claude Code，让它帮你安装家庭服务。")
                .foregroundStyle(FamilyDesign.muted).fixedSize(horizontal: false, vertical: true)
            if let prompt = Self.prompt {
                Button {
                    UIPasteboard.general.string = prompt
                    copied = true
                } label: {
                    Label(copied ? String(localized: "已复制，去电脑粘贴") : String(localized: "复制安装提示词"), image: copied ? "LuCheck" : "LuCopy")
                }
                .buttonStyle(FamilyAction(.start))
                .accessibilityIdentifier("copy-install-prompt")
            }
            ShareLink(item: Self.page) {
                Label("把安装页发到电脑", image: "LuUpload")
            }
            .buttonStyle(FamilyAction(.secondary))
        }
        .familyPanel()
    }
}

private struct StepHeading: View {
    let number: Int
    let title: String

    var body: some View {
        HStack(spacing: 12) {
            Text(String(number))
                .font(FamilyDesign.mono)
                .foregroundStyle(FamilyDesign.primaryLabel)
                .padding(6)
                .frame(minWidth: 32, minHeight: 32)
                .background(FamilyDesign.text, in: Circle())
            Text(title).font(FamilyDesign.title)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    func familyPanel() -> some View {
        padding(20)
            .background(FamilyDesign.surface, in: RoundedRectangle(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(FamilyDesign.border) }
    }

    func familyInput() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 48)
            .background(FamilyDesign.well, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(FamilyDesign.border) }
    }
}

struct ShareableInvite: Identifiable {
    var id: String { pendingID }
    let message: String
    let name: String
    let pendingID: String

    // A lost POST response is ambiguous. Never issue another ticket on retry:
    // recover only a new pending ID for this recipient, including paired rows.
    static func create(name: String, policy: ReplyPolicy, previous: [FamilyMember],
                       post: (String, Data) async throws -> String,
                       members: () async throws -> [FamilyMember]) async throws -> Self {
        let body = try policy.invitationBody(label: name)
        do {
            let message = try await post("family/invitations", body)
            return try Self(message: message, name: name)
        } catch {
            try Task.checkCancellation()
            let old = Set(previous.compactMap { $0.paired ? $0.pendingID : $0.id })
            let updated = try await members()
            let ids = updated.filter { $0.label == name }.compactMap { $0.paired ? $0.pendingID : $0.id }
            guard let id = ids.first(where: { !old.contains($0) }) else { throw error }
            let message = try await post("family/invitation", JSONEncoder().encode(["id": id]))
            let recovered = try Self(message: message, name: name)
            guard recovered.pendingID == id else { throw URLError(.badServerResponse) }
            return recovered
        }
    }

    init(message: String, name: String) throws {
        guard let code = Pairing.parse(message)?.invite else { throw URLError(.cannotParseResponse) }
        // Preserve the machine-readable fields for older phones.
        self.message = message
            .replacingOccurrences(of: "「在干嘛」家人口令 #WC1.", with: String(localized: "家人邀请") + " #WC1.")
            .replacingOccurrences(of: "长按这条消息，点「复制」，再打开「在干嘛」",
                                  with: String(localized: "复制整条邀请，再打开「在干嘛」。"))
        self.name = name
        // family_overview identifies an unused invitation by its digest, never by the display name.
        pendingID = SHA256.hash(data: Data(code.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct FamilyAdminScreen: View {
    @EnvironmentObject private var storefront: FamilyStorefront
    let switchRole: () -> Void
    @EnvironmentObject private var notifications: FamilyNotificationDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("childNotificationsToken") private var registeredToken = ""
    private enum Destination: Hashable {
        case handoffs
        case conversation(FamilyConversation)
    }

    @ScaledMetric private var pasteHeight: CGFloat = 52
    @State private var path: [Destination] = []
    @State private var reminders: ReminderState = .idle
    @State private var retryDisabling = false
    @AppStorage("childFamilyReadMarkers") private var readMarkers = Data()
    @State private var recentDirect: [String: FamilyMember.Direct] = [:]
    @State private var resolving: Set<Int64> = []
    @State private var failedHandoffs: Set<Int64> = []
    @State private var resolvedHandoffs: Set<Int64> = []
    @State private var connection = FamilyConnection.load()
    @State private var overview: FamilyOverview?
    @State private var refreshRevision = 0
    @State private var endpoint = ""
    @State private var token = ""
    @State private var manualPaste: Int?
    @State private var label = ""
    @State private var invitation: ShareableInvite?
    @State private var copiedID: String?
    @State private var copiedRepair = false
    @State private var canRepair = false
    @FocusState private var editingName: Bool
    @State private var showingDemo = false
    @State private var showingInvite = false
    @State private var revoking: FamilyMember?
    @State private var confirmingExit = false
    @State private var confirmingDeletion = false
    @State private var deletionFailed = false
    @State private var reopened: ShareableInvite?
    @State private var busy = false
    @State private var error: String?

    private var setup: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("只用手机体验").font(FamilyDesign.title)
                Text("无需电脑或口令。在这部手机上体验邀请和双向留言，退出后不保留演示数据。")
                    .foregroundStyle(FamilyDesign.muted).fixedSize(horizontal: false, vertical: true)
                FamilyDemoLink(showing: $showingDemo)
                Divider()
                Text("连接真实家人").font(FamilyDesign.title)
                InstallGuide()
                VStack(alignment: .leading, spacing: 16) {
                    StepHeading(number: 2, title: String(localized: "连接这部手机"))
                    Text("复制电脑生成的管理邀请，回到这里粘贴。管理邀请只给自己用。")
                        .foregroundStyle(FamilyDesign.muted)
                    FamilyPasteControl(identifier: "family-setup-paste",
                                       onPaste: useManagementInvite, onFailure: {
                        error = String(localized: "没能读取管理邀请，请重新复制后再粘贴。")
                    })
                    .frame(maxWidth: .infinity).frame(minHeight: pasteHeight)
                    .disabled(busy)
                    if busy { ProgressView("正在连接…") }
                    if let error {
                        Text(error).font(.callout).foregroundStyle(FamilyDesign.danger)
                        if canRepair {
                            Button(copiedRepair ? String(localized: "已复制，发给电脑上的 AI") : String(localized: "复制排查提示词")) {
                                UIPasteboard.general.string = NSLocalizedString("connection.repair", comment: "Troubleshooting prompt for the computer")
                                copiedRepair = true
                            }
                            .buttonStyle(FamilyAction(.secondary))
                        }
                    }
                }
                .familyPanel()
                DisclosureGroup("高级选项 · 手动连接") {
                    VStack(spacing: 12) {
                        Text("家庭服务地址")
                        TextField("", text: $endpoint).accessibilityLabel("家庭服务地址")
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("family-service-address")
                            .keyboardType(.URL)
                            .familyInput()
                        Text("管理员口令")
                        ManagementTokenField(token: $token, revision: $manualPaste).familyInput().disabled(busy)
                        Button("连接") { connect() }
                            .buttonStyle(FamilyAction(.confirm))
                            .disabled(busy || endpoint.isEmpty || token.isEmpty)
                    }
                    .padding(.top, 12)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
                .font(.callout)
            }
            .frame(maxWidth: 560)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func dashboard(_ connection: FamilyConnection) -> some View {
        List {
            if let error {
                Button { Task { await refresh(connection) } } label: {
                    Label(error, image: "LuRefreshCw").foregroundStyle(FamilyDesign.danger)
                }
                .disabled(busy)
            }
            if overview == nil && error == nil {
                ProgressView("正在加载家人…")
            } else if overview != nil && conversations.isEmpty {
                invitationSection(connection)
                messageSection(connection)
            } else {
                messageSection(connection)
                invitationSection(connection)
            }
            memberSection
            Section("设置") {
                Button("选择身份", action: switchRole).disabled(busy || reminders.busy)
                FamilyPrivacy()
                Button {
                    Task { await toggleNotifications(connection) }
                } label: {
                    if case .failed = reminders, registeredToken.isEmpty {
                        Label("留言提醒未开启，点此重试", image: "FamilyBell")
                    } else {
                        Label(registeredToken.isEmpty ? String(localized: "开启留言提醒") : String(localized: "关闭留言提醒"), image: "FamilyBell")
                    }
                }.disabled(busy || reminders.busy)
                .accessibilityIdentifier("toggle-reminders")
                reminderFeedback
                Button { confirmingExit = true } label: {
                    Label("退出管理员连接", image: "LuExternalLink")
                }.disabled(busy || reminders.busy).accessibilityIdentifier("disconnect-admin")
                Button("删除家庭数据", role: .destructive) { confirmingDeletion = true }
                    .disabled(busy || reminders.busy).accessibilityIdentifier("delete-family")
            }
            .listRowBackground(FamilyDesign.surface)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if editingName {
                generateButton(connection)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12).background(FamilyDesign.surface)
            }
        }
        .refreshable { await refresh(connection) }
    }

    @ViewBuilder private var reminderFeedback: some View {
        switch reminders {
        case .idle: EmptyView()
        case .asking, .registering, .updating:
            ProgressView("正在更新留言提醒…")
        case .enabled: Text("留言提醒已开启").fixedSize(horizontal: false, vertical: true).foregroundStyle(FamilyDesign.success)
        case .disabled: Text("留言提醒已关闭").foregroundStyle(FamilyDesign.muted)
        case .failed(let message):
            if let connection {
                Button { Task { await retryReminders(connection) } } label: {
                    Text(message).foregroundStyle(FamilyDesign.danger).fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 48)
                }.disabled(busy).accessibilityIdentifier("retry-reminders")
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let connection { dashboard(connection) } else { setup }
            }
            .background(FamilyDesign.paper.ignoresSafeArea())
            .navigationTitle("家人")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if connection == nil { Button("选择身份", action: switchRole).disabled(busy) }
                }
            }
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .handoffs:
                    handoffList
                case .conversation(let conversation):
                    if let connection {
                        FamilyConversationScreen(connection: connection, conversation: conversation, onRead: { message in
                            guard self.connection?.token == connection.token else { return }
                            markRead(message, in: conversation, connection: connection)
                        }) { parent, message in
                            recentDirect[parent] = message
                        }
                        .id(conversation.id)
                    }
                }
            }
            .confirmationDialog("退出管理员连接", isPresented: $confirmingExit, titleVisibility: .visible) {
                Button("仅退出这部手机", role: .destructive) {
                    if let connection { Task { await disconnect(connection) } }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("家长仍保持配对，家庭服务保留聊天记录。再次管理需要重新粘贴管理邀请。")
            }
            .alert("删除家庭数据", isPresented: $deletionFailed) {
                Button("关闭", role: .cancel) {}
            } message: {
                Text("未能确认全部删除。配对可能已撤销，请检查家庭服务版本和网络后重试。")
            }
            .sheet(isPresented: $confirmingDeletion) {
                FamilyHold(name: String(localized: "删除家庭数据"), consequence: String(localized: "将解除家人配对，撤销普通邀请，删除家庭服务上的聊天、照片、语音、转告和提醒登记，并清除本机管理连接和待发送内容。其他手机上的副本和备份不受影响。此操作无法撤销。")) {
                    if let connection { Task { await deleteFamily(connection) } }
                }
            }
            .sheet(item: $reopened) { item in
                ScrollView { invitationCard(item, allowAnother: false).padding(20) }
                    .background(FamilyDesign.paper)
            }
            .sheet(item: $revoking) { member in
                FamilyHold(name: member.label, consequence: member.paired
                           ? String(localized: "\(member.label) 需要新的邀请才能重新配对。")
                           : String(localized: "撤销后，这条邀请将无法使用。")) {
                    if let connection { Task { await revoke(member, connection: connection) } }
                }
            }
            .task {
                if let connection {
                    if notifications.pendingTap == nil { await refresh(connection) }
                    if !registeredToken.isEmpty { UIApplication.shared.registerForRemoteNotifications() }
                }
            }
            .onReceive(notifications.$token) { token in
                guard let token, let connection,
                      reminders == .registering || (!reminders.busy && !registeredToken.isEmpty && registeredToken != token)
                else { return }
                retryDisabling = false
                reminders = .updating
                Task { await updateNotificationToken(token, connection: connection) }
            }
            .onReceive(notifications.$registrationFailed) { failed in
                if failed && (reminders == .registering || (!reminders.busy && !registeredToken.isEmpty)) {
                    retryDisabling = false
                    reminders = .failed(String(localized: "未能注册 iPhone 提醒，请稍后重试。"))
                }
            }
            .task(id: reminders) {
                guard reminders == .registering else { return }
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                if reminders == .registering {
                    retryDisabling = false
                    reminders = .failed(String(localized: "未能注册 iPhone 提醒，请稍后重试。"))
                }
            }
            .onChange(of: path) { _, destinations in
                if destinations.isEmpty, let connection { Task { await refresh(connection) } }
            }
            .task(id: scenePhase == .active && path.isEmpty ? connection?.url : nil) {
                guard scenePhase == .active, path.isEmpty, let current = connection else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    guard !busy, path.isEmpty, overview != nil else { continue }
                    // Leave controls usable and preserve drafts during background updates.
                    let revision = refreshRevision
                    guard let update: FamilyOverview = try? await current.request("family"),
                          !Task.isCancelled, !busy, revision == refreshRevision, connection?.url == current.url,
                          connection?.token == current.token, overview != nil else { continue }
                    applyOverview(update)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, notifications.pendingTap == nil, let connection {
                    Task { await refresh(connection) }
                }
            }
        }
        .familyDemo(isPresented: $showingDemo)
        // Keep observing while a different conversation covers the dashboard.
        .onChange(of: scenePhase == .active && !busy ? notifications.pendingTap : nil, initial: true) { _, tap in
            guard let tap else { return }
            guard let connection else {
                notifications.pendingTap = nil
                return
            }
            Task { await open(tap, connection: connection) }
        }
        .tint(FamilyDesign.text)
        .foregroundStyle(FamilyDesign.text)
    }
}

extension FamilyAdminScreen {
    private func open(_ tap: FamilyNotificationDelegate.Tap, connection: FamilyConnection) async {
        guard !busy, notifications.pendingTap == tap else { return }
        await refresh(connection)
        guard notifications.pendingTap == tap, scenePhase == .active,
              self.connection?.url == connection.url, self.connection?.token == connection.token else { return }
        notifications.pendingTap = nil
        let available = conversations
        var target = tap.target
        if case .conversation(let session) = target,
           let parent = overview?.conversations.first(where: { $0.id == session })?.parent {
            target = .parent(parent)
        }
        let id = target.conversationID(in: available.map { ($0.id, $0.parent) },
                                           pendingParents: overview?.handoffs?.map(\.parent) ?? [])
        if let id, let conversation = available.first(where: { $0.id == id }) {
            path = [.conversation(conversation)]
        } else {
            path = [.handoffs]
        }
    }

    private var handoffList: some View {
        List {
            if overview == nil {
                if let connection, error != nil {
                    Button("无法加载留言，点此重试") { Task { await refresh(connection) } }
                } else {
                    ProgressView("正在加载留言")
                }
            } else if overview?.handoffs?.isEmpty != false {
                Text("暂无待处理转告")
            }
            ForEach(overview?.handoffs ?? []) { handoff in
                VStack(alignment: .leading, spacing: 8) {
                    Text(senderName(handoff)).font(.headline)
                    Text(handoff.text)
                    if let conversation = conversations.first(where: { $0.parent == handoff.parent }) {
                        NavigationLink("打开\(conversation.label)的会话", value: Destination.conversation(conversation))
                    }
                    if let connection {
                        Button(resolving.contains(handoff.id) ? String(localized: "正在处理…") :
                               failedHandoffs.contains(handoff.id) ? String(localized: "处理失败，点此重试") : String(localized: "标记已处理")) {
                            Task { await resolve(handoff, connection: connection) }
                        }.disabled(resolving.contains(handoff.id))
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(FamilyDesign.paper)
        .navigationTitle("待处理转告")
        .refreshable { if let connection { await refresh(connection) } }
    }
}

// MARK: - Family list and invitations

extension FamilyAdminScreen {
    private var validLabel: Bool {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let connection else { return false }
        return storefront.policy != .checking && ManagementPaste.acceptsName(name, token: connection.token) && (1...40).contains(name.unicodeScalars.count)
    }

    private func generateButton(_ connection: FamilyConnection) -> some View {
        Button("生成邀请") { createInvitation(connection) }
            .buttonStyle(FamilyAction(.start))
            .disabled(busy || !validLabel)
    }

    private func invitationCard(_ invitation: ShareableInvite, allowAnother: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "给\(invitation.name)的邀请"), image: "LuMail")
                .font(FamilyDesign.title)
            Text(String(localized: "请单独发给\(invitation.name)。对方复制整条邀请，打开「在干嘛」，选「我是家长」后粘贴。"))
                .foregroundStyle(FamilyDesign.muted)
            if let child = Pairing.childName(in: invitation.message) {
                Text(String(localized: "家人将看到你的名字：\(child)"))
            }
            DisclosureGroup("查看邀请原文") {
                Text(verbatim: invitation.message).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ShareLink(item: invitation.message) {
                Label(String(localized: "分享给\(invitation.name)"), image: "LuUpload")
            }
            .buttonStyle(FamilyAction(.start))
            Button {
                UIPasteboard.general.setItems([["public.utf8-plain-text": invitation.message]],
                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                copiedID = invitation.pendingID
            } label: {
                Label(copiedID == invitation.pendingID ? String(localized: "已复制完整邀请") : String(localized: "复制完整邀请"), image: "LuCopy")
            }
            .buttonStyle(FamilyAction(.secondary))
            .accessibilityIdentifier("copy-family-invite")
            Text("复制的邀请会在 10 分钟后从剪贴板清除。").font(.footnote).foregroundStyle(FamilyDesign.muted)
            if allowAnother {
                Button("邀请其他家人") {
                    self.invitation = nil
                    showingInvite = true
                }
                .buttonStyle(.borderless)
                .frame(maxWidth: .infinity, minHeight: 44)
            } else {
                Button("关闭") { reopened = nil }.buttonStyle(FamilyAction(.secondary))
            }
        }
        .padding(.top, 12)
    }

    private func invitationSection(_ connection: FamilyConnection) -> some View {
        Section {
            if let invitation {
                invitationCard(invitation, allowAnother: true)
            } else if showingInvite || conversations.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Label("邀请家人", image: "LuPlus").font(FamilyDesign.title)
                    if storefront.policy == .checking { ProgressView("正在确认 App Store 地区…") }
                    Text("你怎么称呼对方？每位家人用一条单独的邀请。")
                        .foregroundStyle(FamilyDesign.muted)
                    Text("称呼，例如妈妈").fixedSize(horizontal: false, vertical: true)
                    TextField("", text: Binding(get: { label }, set: { value in
                        if ManagementPaste.acceptsName(value, token: connection.token) { label = value }
                    })).accessibilityLabel("称呼，例如妈妈")
                        .accessibilityIdentifier("family-invite-label")
                        .focused($editingName)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { if validLabel && !busy { createInvitation(connection) } else { editingName = false } }
                        .familyInput()
                        .disabled(busy)
                    if label.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > 40 {
                        Text("称呼最多 40 个字。").font(.callout).foregroundStyle(FamilyDesign.danger)
                    }
                    if !editingName { generateButton(connection) }
                }
                .padding(.vertical, 12)
            } else {
                Button { showingInvite = true } label: { Label("邀请家人", image: "LuPlus") }
                    .accessibilityIdentifier("open-family-invite")
            }
        }
        .listRowBackground(FamilyDesign.surface)
    }

    private func messageSection(_ connection: FamilyConnection) -> some View {
        Section("家人留言") {
            if let overview {
                LabeledContent(String(localized: "家人发来的消息总数"), value: String(overview.parentMessageCount))
                    .accessibilityIdentifier("family-message-count")
            }
            Button {
                path = [.handoffs]
                Task { await refresh(connection) }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(String(localized: "待处理转告"), value: overview.flatMap { $0.handoffs?.count }.map(String.init) ?? "—")
                    if let newest = overview?.handoffs?.first {
                        Text(String(localized: "\(senderName(newest))：\(newest.text)"))
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("family-handoffs")
            if overview != nil && conversations.isEmpty { Text("家人配对后，会在这里看到会话。").foregroundStyle(.secondary) }
            ForEach(conversations) { conversation in
                NavigationLink(value: Destination.conversation(conversation)) {
                    HStack(spacing: 12) {
                        Text(String(conversation.label.prefix(1))).font(.headline)
                            .frame(width: 40, height: 40)
                            .background(FamilyDesign.well, in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(conversation.label).font(.headline)
                            if isUnread(conversation, connection: connection) {
                                Text("有新留言").font(.callout.weight(.semibold))
                                    .accessibilityIdentifier("family-unread")
                            }
                            if let member = member(for: conversation) {
                                Text("已配对").font(.caption).foregroundStyle(FamilyDesign.success)
                                if member.pendingID != nil { Text("新邀请待使用").font(.caption) }
                            }
                            Text(preview(for: conversation))
                                .font(.subheadline).lineLimit(2).foregroundStyle(FamilyDesign.muted)
                        }
                    }
                }
                .swipeActions(allowsFullSwipe: false) {
                    if let member = member(for: conversation) {
                        if let pending = member.pending {
                            Button("重新分享") { Task { await reopen(pending, connection: connection) } }
                            Button("撤销邀请", role: .destructive) { revoking = pending }
                        }
                        Button("解除配对", role: .destructive) { revoking = member }
                    }
                }
                .accessibilityIdentifier("family-conversation-\(conversation.id)")
            }
        }
        .listRowBackground(FamilyDesign.surface)
    }

    private var markers: [String: String] {
        (try? JSONDecoder().decode([String: String].self, from: readMarkers)) ?? [:]
    }

    // Do not write message text or family names to preferences.
    private func fingerprint(_ fields: [String], _ connection: FamilyConnection) -> String {
        let material = [connection.token, connection.url.absoluteString] + fields
        let bytes = material.map { "\($0.utf8.count):\($0)" }.joined().utf8
        return Data(SHA256.hash(data: Data(bytes))).base64EncodedString()
    }

    private func marker(_ message: FamilyConversation.Message, _ connection: FamilyConnection) -> String {
        fingerprint([message.sessionID ?? "", message.id, message.mediaID ?? "", message.text], connection)
    }

    private func markRead(_ message: FamilyConversation.Message, in thread: FamilyConversation, connection: FamilyConnection) {
        var values = markers
        values[fingerprint([thread.parent ?? thread.id], connection)] = marker(message, connection)
        if let data = try? JSONEncoder().encode(values) { readMarkers = data }
    }

    private func isUnread(_ thread: FamilyConversation, connection: FamilyConnection) -> Bool {
        guard let last = FamilyConversation.lastParent(in: thread.messages) else { return false }
        return markers[fingerprint([thread.parent ?? thread.id], connection)] != marker(last, connection)
    }

    private func preview(for conversation: FamilyConversation) -> String {
        if let parent = conversation.parent,
           let text = conversation.directPreview(saved: overview?.members.first { $0.id == parent }?.lastDirect,
                                                 recent: recentDirect[parent]) {
            return String(localized: "我：\(text)")
        }
        guard let last = conversation.messages.last(where: { storefront.policy == .ai || $0.sender == "user" }) else { return String(localized: "已配对，打个招呼吧") }
        if last.hasVoice == true { return String(localized: "语音消息") }
        if last.hasPhoto == true { return String(localized: "照片") }
        return last.sender == "user" ? ChatAttachment.localizedText(last.text) : String(localized: "AI 代答 · \(last.text)")
    }

    private func senderName(_ handoff: FamilyOverview.Handoff) -> String {
        overview?.members.first { $0.id == handoff.parent }?.label ?? String(localized: "家人")
    }

    private func member(for conversation: FamilyConversation) -> FamilyMember? {
        FamilyMember.rows(overview?.members ?? []).first { $0.paired && $0.id == conversation.parent }
    }

    @ViewBuilder private var memberSection: some View {
        let pending = FamilyMember.rows(overview?.members ?? []).filter { !$0.paired }
        if !pending.isEmpty {
            Section("待配对") {
                ForEach(pending) { member in
                    Button {
                        if let connection { Task { await reopen(member, connection: connection) } }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: member.label)
                            Text("查看并分享邀请").font(.callout).foregroundStyle(FamilyDesign.muted)
                        }.frame(minHeight: 48)
                    }
                    .disabled(busy).accessibilityIdentifier("reopen-family-invite")
                    .swipeActions(allowsFullSwipe: false) {
                        Button("撤销邀请", role: .destructive) { revoking = member }
                    }
                }
            }.listRowBackground(FamilyDesign.surface)
        }
    }

    private var conversations: [FamilyConversation] {
        guard let overview else { return [] }
        let known = Set(overview.conversations.compactMap(\.parent))
        return overview.threads + overview.members.filter { $0.paired && !known.contains($0.id) }.map {
            FamilyConversation(id: "member-\($0.id)", label: $0.label, messages: [], parent: $0.id)
        }
    }
}

// MARK: - Family service actions

extension FamilyAdminScreen {
    private func connect() {
        canRepair = false
        guard let url = familyHTTPSOrigin(endpoint) else {
            error = String(localized: "请输入家庭服务的 HTTPS 地址。")
            return
        }
        connect(FamilyConnection(url: url, token: token), pastedAt: manualPaste)
    }

    private func useManagementInvite(_ text: String, change: Int) {
        canRepair = false
        if let prompt = InstallGuide.prompt, text.trimmingCharacters(in: .whitespacesAndNewlines) == prompt.trimmingCharacters(in: .whitespacesAndNewlines) {
            error = String(localized: "这是电脑安装提示词。请在电脑上运行，然后粘贴生成的管理邀请。")
            return
        }
        guard let setup = FamilySetup.parse(text) else {
            if Pairing.parse(text) != nil {
                error = String(localized: "这是家人邀请。请点「选择身份」，选「我是家长」后粘贴。")
                return
            }
            error = String(localized: "没找到管理邀请。请复制包含家庭服务和管理口令的整条消息。")
            return
        }
        connect(FamilyConnection(url: setup.origin, token: setup.token), pastedAt: change)
    }

    private func connect(_ candidate: FamilyConnection, pastedAt: Int? = nil) {
        copiedRepair = false
        canRepair = false
        #if !targetEnvironment(simulator)
        if let host = candidate.url.host?.lowercased(),
           ["localhost", "localhost.", "0.0.0.0", "::1", "[::1]"].contains(host) || host.hasPrefix("127.") {
            canRepair = true
            error = String(localized: "连接失败。这个地址只能在电脑上使用，请让电脑上的 AI 提供手机可访问的地址。")
            return
        }
        #endif
        Task {
            guard !busy else { return }
            busy = true
            defer { busy = false }
            do {
                let result: FamilyOverview = try await candidate.request("family")
                try candidate.save()
                ManagementPaste.clear(.general, ifUnchanged: pastedAt)
                manualPaste = nil
                connection = candidate
                overview = result
                token = ""
                endpoint = ""
                error = nil
            } catch {
                canRepair = true
                if case FamilyRequestError.unauthorized = error {
                    self.error = String(localized: "连接失败。管理口令不匹配，请重新复制最新的管理邀请。")
                } else {
                    self.error = String(localized: "连接失败。请确认电脑在线、家庭服务正在运行。也可以把排查提示词发给电脑上的 AI。")
                }
            }
        }
    }

    private func applyOverview(_ result: FamilyOverview) {
        var update = result
        update.handoffs?.removeAll { resolvedHandoffs.contains($0.id) }
        if let invitation, !update.members.contains(where: { (!$0.paired && $0.id == invitation.pendingID) || $0.pendingID == invitation.pendingID }) {
            self.invitation = nil
        }
        if let reopened, !update.members.contains(where: { $0.id == reopened.pendingID || $0.pendingID == reopened.pendingID }) {
            self.reopened = nil
        }
        overview = update
    }

    private func refresh(_ connection: FamilyConnection) async {
        guard !busy else { return }
        refreshRevision += 1
        busy = true
        defer { busy = false }
        do {
            let update: FamilyOverview = try await connection.request("family")
            applyOverview(update)
            error = nil
        } catch FamilyRequestError.unauthorized {
            endLocalConnection()
            if self.connection == nil { error = String(localized: "管理员口令已失效，请粘贴新的管理邀请。") }
        } catch {
            overview = nil
            self.error = String(localized: "无法读取家人和会话。请检查连接后重试。")
        }
    }

    private struct Invitation: Decodable { let invitation: String }

    private func reopen(_ member: FamilyMember, connection: FamilyConnection) async {
        guard !busy, !member.paired else { return }
        busy = true
        editingName = false
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["id": member.id])
            let result: Invitation = try await connection.request("family/invitation", body: body)
            let item = try ShareableInvite(message: result.invitation, name: member.label)
            guard item.pendingID == member.id else { throw URLError(.badServerResponse) }
            copiedID = nil
            reopened = item
            error = nil
        } catch {
            self.error = String(localized: "无法取回邀请，请刷新列表或更新家庭服务。")
        }
    }

    private func createInvitation(_ connection: FamilyConnection) {
        guard validLabel, !busy else { return }
        editingName = false
        let recipient = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let policy = storefront.policy
        let previous = overview?.members ?? []
        busy = true
        refreshRevision += 1
        Task {
            defer { busy = false }
            do {
                let created = try await ShareableInvite.create(name: recipient, policy: policy, previous: previous,
                    post: { path, body in
                        let result: Invitation = try await connection.request(path, body: body)
                        return result.invitation
                    }, members: {
                        let result: FamilyOverview = try await connection.request("family")
                        return result.members
                    })
                guard self.connection?.url == connection.url, self.connection?.token == connection.token,
                      policy == storefront.policy else { return }
                copiedID = nil
                invitation = created
                showingInvite = false
                label = ""
                error = nil
                // The next background refresh reconciles the list. A failed
                // follow-up GET must not discard a successfully created invite.
            } catch {
                self.error = String(localized: "生成邀请失败。请刷新家人列表后再试。")
            }
        }
    }

    private func revoke(_ member: FamilyMember, connection: FamilyConnection) async {
        struct Receipt: Decodable { let id: String }
        guard !busy else { return }
        busy = true
        do {
            let body = try JSONEncoder().encode(["id": member.id])
            let receipt: Receipt = try await connection.request("family/revoke", body: body)
            guard receipt.id == member.id else { throw URLError(.badServerResponse) }
            if invitation?.pendingID == member.id { invitation = nil }
            if member.paired {
                var values = markers
                values.removeValue(forKey: fingerprint([member.id], connection))
                if let data = try? JSONEncoder().encode(values) { readMarkers = data }
            }
            busy = false
            await refresh(connection)
        } catch {
            self.error = String(localized: "撤销失败，请刷新后重试。")
            busy = false
        }
    }

    private func retryReminders(_ connection: FamilyConnection) async {
        guard !busy, !reminders.busy else { return }
        if retryDisabling {
            await toggleNotifications(connection)
            return
        }
        reminders = .asking
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .denied {
            reminders = .failed(String(localized: "可在 iPhone 设置中允许「在干嘛」发送提醒。"))
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                await UIApplication.shared.open(url)
            }
            return
        }
        reminders = .idle
        await toggleNotifications(connection, retryEnable: true)
    }

    private func toggleNotifications(_ connection: FamilyConnection, retryEnable: Bool = false) async {
        guard !reminders.busy else { return }
        retryDisabling = !retryEnable && !registeredToken.isEmpty
        do {
            if !retryDisabling {
                reminders = .asking
                let center = UNUserNotificationCenter.current()
                guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                    reminders = .failed(String(localized: "可在 iPhone 设置中允许「在干嘛」发送提醒。"))
                    return
                }
                guard self.connection?.token == connection.token else { return }
                reminders = .registering
                UIApplication.shared.registerForRemoteNotifications()
            } else {
                reminders = .updating
                try await setNotification(registeredToken, enabled: false, connection)
                registeredToken = ""
                UIApplication.shared.unregisterForRemoteNotifications()
                retryDisabling = false
                reminders = .disabled
            }
        } catch {
            reminders = .failed(String(localized: "无法更新留言提醒，请重试。"))
        }
    }

    private func updateNotificationToken(_ token: String, connection: FamilyConnection) async {
        let previous = registeredToken
        do {
            try await setNotification(token, enabled: true, connection)
            guard self.connection?.token == connection.token else { return }
            if !previous.isEmpty && previous != token {
                do {
                    try await setNotification(previous, enabled: false, connection)
                } catch {
                    // Keep the previous registration authoritative if rotation failed.
                    try? await setNotification(token, enabled: false, connection)
                    throw error
                }
            }
            guard self.connection?.token == connection.token else { return }
            registeredToken = token
            reminders = .enabled
        } catch {
            reminders = .failed(String(localized: "提醒未连接到家庭服务，请重试。"))
        }
    }

    private func setNotification(_ token: String, enabled: Bool, _ connection: FamilyConnection) async throws {
        struct Registration: Codable { let token: String; let enabled: Bool }
        struct Receipt: Decodable { let enabled: Bool }
        let data = try JSONEncoder().encode(Registration(token: token, enabled: enabled))
        let result: Receipt = try await connection.request("family/notifications", body: data)
        guard result.enabled == enabled else { throw URLError(.badServerResponse) }
    }

    private func resolve(_ handoff: FamilyOverview.Handoff, connection: FamilyConnection) async {
        struct Receipt: Decodable { let id: Int64 }
        guard resolving.insert(handoff.id).inserted else { return }
        defer { resolving.remove(handoff.id) }
        failedHandoffs.remove(handoff.id)
        do {
            let data = try JSONEncoder().encode(["id": handoff.id])
            let receipt: Receipt = try await connection.request("family/resolve-handoff", body: data)
            guard receipt.id == handoff.id else { throw URLError(.badServerResponse) }
            resolvedHandoffs.insert(handoff.id)
            overview?.handoffs?.removeAll { $0.id == handoff.id }
        } catch {
            failedHandoffs.insert(handoff.id)
        }
    }

    private func deleteFamily(_ connection: FamilyConnection) async {
        struct Receipt: Decodable { let deleted: Bool }
        guard !busy, !reminders.busy else { return }
        busy = true
        defer { busy = false }
        do {
            let body = try JSONEncoder().encode(["confirm": "delete-family-data"])
            let receipt: Receipt = try await connection.request("family/delete-data", body: body)
            guard receipt.deleted else { throw URLError(.badServerResponse) }
            let folder = URL.applicationSupportDirectory.appending(path: "FamilyOutbox", directoryHint: .isDirectory)
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            endLocalConnection()
            if self.connection == nil { switchRole() }
        } catch {
            deletionFailed = true
        }
    }

    private func disconnect(_ connection: FamilyConnection) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            if !registeredToken.isEmpty {
                do {
                    try await setNotification(registeredToken, enabled: false, connection)
                } catch FamilyRequestError.unauthorized {}
            }
            endLocalConnection()
        } catch {
            self.error = String(localized: "无法退出管理员连接，请检查网络后重试。")
        }
    }

    private func endLocalConnection() {
        guard FamilyConnection.remove() else {
            error = String(localized: "无法清除管理员连接，请重试。")
            return
        }
        readMarkers = Data()
        retryDisabling = false
        registeredToken = ""
        UIApplication.shared.unregisterForRemoteNotifications()
        path = []
        reminders = .idle
        recentDirect = [:]
        notifications.pendingTap = nil
        self.connection = nil
        reopened = nil
        overview = nil
        invitation = nil
        label = ""
        showingInvite = false
        resolvedHandoffs = []
        failedHandoffs = []
        error = nil
    }
}
