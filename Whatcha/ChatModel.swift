import Combine
import Foundation
import SwiftUI
import WhatchaCore

@MainActor
final class ChatModel: ObservableObject {
    @Published private(set) var snapshot: ChatSnapshot
    @Published private(set) var status: Status
    @Published private(set) var pairingError: String?
    @Published private(set) var replacingPairing = false
    @Published private(set) var directRepliesDelayed = false
    private let store: ChatStore
    private let pairingStore: PairingStore
    private var pairing: Pairing?
    private let identity: Identity
    private var link: AgentLink?
    private var reconnectDelay: Double = 5
    private var retry: DispatchWorkItem?
    private var deadline: DispatchWorkItem?
    private var replacementName: String?

    @Published private(set) var policy: ReplyPolicy = .checking
    @Published var askingConsent = false
    @Published private(set) var confirmationFailed = false
    private var observation: AnyCancellable?
    private var confirmation: Task<Void, Never>?
    var lines: [Line] { policy.visible(snapshot.lines) }
    private var consent: AIConsent? { pairing.map { AIConsent(agent: $0.agent) } }

    func allowAI() {
        guard policy == .ai else { return }
        consent?.accept()
        resumeSending()
    }

    func declineAI() {
        guard policy == .ai else { return }
        for index in snapshot.lines.indices where snapshot.lines[index].delivery == .queued {
            snapshot.lines[index].delivery = .failed
            snapshot.lines[index].failure = .notSent
        }
        save()
    }

    func resumeSending() {
        confirmationFailed = false
        sendQueued()
    }

    private func cancelConfirmation() {
        confirmation?.cancel()
        confirmation = nil
        confirmationFailed = false
    }

    var displayName: String {
        snapshot.childName == nil && snapshot.title == "孩子" ? String(localized: "孩子") : snapshot.title
    }
    var header: String { status == .connecting ? String(localized: "\(displayName)(连接中…)") : displayName }
    var needsPairing: Bool { canPastePairing(pairing, status: status) }
    var childMessagesOrigin: URL? { pairing?.accepted == true ? pairing?.familyOrigin : nil }

    init(identity: Identity, storefront: FamilyStorefront) {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #if DEBUG
        let isolated = ProcessInfo.processInfo.environment["WHATCHA_TEST_CHAT_STORE"].flatMap(UUID.init(uuidString:))
        #else
        let isolated: UUID? = nil
        #endif
        let fileName = isolated.map { "test-chat-\($0.uuidString).json" } ?? "chat.json"
        store = ChatStore(url: directory.appendingPathComponent(fileName))
        var saved = store.load()
        saved.lines = saved.lines.clearingAnsweredFailures()
        saved.title = saved.childName ?? (saved.title == "小乐" ? "孩子" : saved.title)
        snapshot = saved
        self.identity = identity
        status = .unpaired
        func subscribe() {
            observation = storefront.$policy.removeDuplicates().sink { [weak self] value in
                guard let self else { return }
                self.cancelConfirmation()
                self.policy = value
                self.askingConsent = false
                self.sendQueued()
            }
        }
        #if DEBUG
        let unpairedTest = ProcessInfo.processInfo.arguments.contains("-uitest-unpaired")
        let rolePickerTest = ProcessInfo.processInfo.arguments.contains("-uitest-role-picker")
        let testSuite = "ai.openonion.whatcha.UITests"
        let defaults = isolated.flatMap { UserDefaults(suiteName: testSuite + "." + $0.uuidString) }
            ?? ((unpairedTest || rolePickerTest) ? UserDefaults(suiteName: testSuite)! : .standard)
        if unpairedTest { defaults.removePersistentDomain(forName: testSuite) }
        pairingStore = PairingStore(defaults: defaults)
        subscribe()
        if unpairedTest { return }
        if rolePickerTest, isolated != nil, ProcessInfo.processInfo.arguments.contains("-uitest-large-chat") {
            snapshot = ChatSnapshot()
            pairing = Pairing(agent: "0x" + String(repeating: "0", count: 64), invite: nil).afterConnected()
            snapshot.title = "Alex"
            snapshot.lines = [Line(fromParent: true, text: "How was your day?", at: 1),
                              Line(fromParent: false, text: "All good", at: 2)]
            if ProcessInfo.processInfo.arguments.contains("-uitest-legacy-photo") {
                snapshot.lines = [Line(fromParent: true, text: "[照片]", at: 1)]
            }
            if ProcessInfo.processInfo.arguments.contains("-uitest-reconnecting") {
                snapshot.lines = [Line(fromParent: true, text: "Hi", at: 1, delivery: .queued)]
                status = .connecting
            } else {
                status = .online
            }
            return
        }
        if rolePickerTest {
            if let pairing = pairingStore.load() { start(pairing) }
            return
        }
        #else
        pairingStore = PairingStore()
        subscribe()
        #endif
        if let pairing = pairingStore.load() ?? Self.loadConfigPairing() {
            start(pairing)
        }
    }

    func paste(_ text: String) {
        guard needsPairing else { return }
        pairingError = pairingPasteHint(pairing, status: status, text: text).map { NSLocalizedString($0, comment: "") }
        if replacingPairing {
            guard pairingError == nil,
                  let proposed = pairingAfterPaste(pairing, status: status, text: text),
                  proposed != pairing else { return }
            replacementName = Pairing.childName(in: text)
            start(proposed)
            return
        }
        guard pairingError == nil,
              let pairing = pairingStore.pair(from: text, status: status),
              pairing != self.pairing else { return }
        snapshot = ChatSnapshot()
        snapshot.childName = Pairing.childName(in: text)
        snapshot.title = snapshot.childName ?? "孩子"
        save()
        start(pairing)
    }

    private func start(_ pairing: Pairing) {
        cancelConfirmation()
        askingConsent = false
        retry?.cancel()
        retry = nil
        deadline?.cancel()
        deadline = nil
        link?.onDisconnected = nil
        link?.onEvent = nil
        link?.drop()
        directRepliesDelayed = false
        self.pairing = pairing
        if pairing.refused && !pairing.accepted {
            status = .refused
            return
        }
        link = AgentLink(pairing: pairing, identity: identity, sessionID: replacingPairing ? nil : snapshot.sessionID,
                         requiresInvitation: replacingPairing)
        link!.onEvent = { [weak self] in self?.received($0) }
        link!.onDisconnected = { [weak self] in self?.disconnected() }
        reconnectDelay = 5
        status = .connecting
        open()
    }

    func send(_ text: String, attachment: ChatAttachment? = nil) {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, link != nil else { return }
        var line = Line(fromParent: true, text: prompt, at: now, delivery: .queued, attachment: attachment)
        if policy == .direct { line.requiresDirect = true }
        snapshot.lines.append(line)
        save()
        sendQueued()
    }

    func retry(_ line: Line) {
        snapshot.lines = snapshot.lines.retry(line)
        save()
        sendQueued()
    }

    func cameBack() {
        guard retryNow(status, waiting: retry != nil) else { return }
        retry?.cancel()
        retry = nil
        status = shownOnReturn(status)
        open()
    }

    func checkConnection() {
        if status == .online, lines.contains(where: { $0.delivery == .sent }) {
            link?.drop()
        }
        cameBack()
    }

    func followChildMessages() async {
        struct FamilyAccess: Decodable { let revoked: Bool }
        guard let origin = childMessagesOrigin, let agent = pairing?.agent else { return }
        let session = URLSession(configuration: .ephemeral, delegate: FamilyRequestDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        while !Task.isCancelled, childMessagesOrigin == origin, pairing?.agent == agent {
            var delay = 3
            do {
                let after = lines.childCursor
                let path = origin.appendingPathComponent("family/child-messages")
                var parts = URLComponents(url: path, resolvingAgainstBaseURL: false)!
                parts.queryItems = [.init(name: "after", value: String(after))]
                let timestamp = String(Int64(Date().timeIntervalSince1970))
                let proof = "whatcha-child-messages-v1\n\(agent)\n\(identity.address)\n\(timestamp)\n\(after)"
                var request = URLRequest(url: parts.url!, timeoutInterval: 15)
                request.setValue(identity.address, forHTTPHeaderField: "X-Whatcha-Parent")
                request.setValue(timestamp, forHTTPHeaderField: "X-Whatcha-Time")
                request.setValue(identity.sign(Data(proof.utf8)), forHTTPHeaderField: "X-Whatcha-Signature")
                let (data, response) = try await session.data(for: request)
                guard !Task.isCancelled, childMessagesOrigin == origin, pairing?.agent == agent else { return }
                let code = (response as? HTTPURLResponse)?.statusCode
                if code == 403, (try? JSONDecoder().decode(FamilyAccess.self, from: data))?.revoked == true {
                    resetPairing(message: String(localized: "此前的家人配对已撤销，请孩子重新发送邀请。"))
                    return
                }
                guard code == 200 else { throw URLError(.badServerResponse) }
                let page = try JSONDecoder().decode(ChildMessagePage.self, from: data)
                directRepliesDelayed = false
                let combined = snapshot.lines.addingChildMessages(page.messages)
                if combined.count != snapshot.lines.count {
                    snapshot.lines = combined
                    save()
                    if page.messages.count == 100 || page.messages.contains(where: { $0.media != nil }) { delay = 0 }
                }
            } catch {
                guard !Task.isCancelled, childMessagesOrigin == origin, pairing?.agent == agent else { return }
                directRepliesDelayed = true
                delay = 10
            }
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    func beginPairingReplacement() {
        replacingPairing = true
        resetPairing()
    }

    func cancelPairingReplacement() {
        guard replacingPairing, let previous = pairingStore.load() else { return }
        replacingPairing = false
        replacementName = nil
        pairingError = nil
        start(previous)
    }

    func needsClipboardRetry() { pairingError = String(localized: "没能读取邀请，请重新复制后再点「粘贴」。") }

    private func resetPairing(message: String? = nil) {
        cancelConfirmation()
        askingConsent = false
        retry?.cancel()
        retry = nil
        deadline?.cancel()
        deadline = nil
        link?.onDisconnected = nil
        link?.onEvent = nil
        link?.drop()
        link = nil
        pairing = nil
        if !replacingPairing { pairingStore.clear() }
        status = .unpaired
        pairingError = message
    }

    private func sendQueued() {
        if policy == .direct && snapshot.lines.contains(where: { $0.delivery == .queued && $0.requiresDirect != true }) {
            for index in snapshot.lines.indices where snapshot.lines[index].delivery == .queued {
                snapshot.lines[index].requiresDirect = true
            }
            save()
        }
        guard let line = snapshot.lines.nextToSend(), let pairing, !replacingPairing,
              !confirmationFailed, policy != .checking else { return }
        let required: ReplyPolicy = line.requiresDirect == true ? .direct : policy
        switch required.requirement(consented: consent?.accepted == true) {
        case .wait: return
        case .consent: askingConsent = true
        case .send: transmit(line)
        case .confirmDirect:
            guard status == .online, confirmation == nil else { return }
            confirmation = Task { [weak self, identity] in
                let allowed: Bool
                do {
                    let request = try pairing.directRequest(identity: identity)
                    let session = URLSession(configuration: .ephemeral, delegate: FamilyRequestDelegate(), delegateQueue: nil)
                    defer { session.finishTasksAndInvalidate() }
                    let (data, response) = try await session.data(for: request)
                    allowed = Pairing.confirmedDirect(status: (response as? HTTPURLResponse)?.statusCode, data: data)
                } catch { allowed = false }
                guard !Task.isCancelled, let self else { return }
                self.confirmation = nil
                guard self.pairing == pairing,
                      self.snapshot.lines.nextToSend()?.id == line.id else { return }
                guard allowed else { self.confirmationFailed = true; return }
                self.transmit(line)
            }
        }
    }

    private func transmit(_ line: Line) {
        guard status == .online, link?.send(line.text, attachment: line.attachment) == true else { return }
        snapshot.lines = snapshot.lines.markSent(line)
        save()
    }

    private func received(_ event: LinkEvent) {
        if replacingPairing {
            switch event {
            case .connected, .refused: break
            case .error: pairingError = String(localized: "没能连接到新的家庭服务。可重试或返回原来的聊天。"); return
            default: return
            }
        }
        switch event {
        case .connected(let sessionID, let running, let history):
            if replacingPairing {
                snapshot = ChatSnapshot()
                snapshot.childName = replacementName
                snapshot.title = replacementName ?? "孩子"
                replacingPairing = false
                replacementName = nil
            }
            pairing = pairing!.afterConnected()
            pairingStore.save(pairing!)
            snapshot.sessionID = sessionID
            snapshot.lines = snapshot.lines.afterReconnect(agentRunning: running, history: policy == .ai ? history : [], now: now)
            deadline?.cancel()
            deadline = nil
            reconnectDelay = 5
            status = .online
        case .profile(let name):
            snapshot.title = snapshot.childName ?? (["小乐", "家人"].contains(name) ? "孩子" : name)
        case .reply(let text):
            let direct = snapshot.lines.first { $0.delivery == .sent }?.requiresDirect == true
            snapshot.lines = (direct ? ReplyPolicy.direct : policy).receiving(text, in: snapshot.lines, at: now)
        case .error(let message): snapshot.lines = snapshot.lines.failOldest(message)
        case .rejected: snapshot.lines = snapshot.lines.requeueSent()
        case .refused: refused()
        }
        save()
        // A host that forgot us must acknowledge CONNECT before another INPUT.
        if case .rejected = event { return }
        sendQueued()
    }

    private func refused() {
        pairing = pairing!.afterRefused()
        if !replacingPairing { pairingStore.save(pairing!) }
        status = .refused
        cancelConfirmation()
        askingConsent = false
        retry?.cancel()
        retry = nil
        deadline?.cancel()
        deadline = nil
    }

    private func disconnected() {
        cancelConfirmation()
        deadline?.cancel()
        deadline = nil
        guard status != .refused else { return }
        if status != .unpaired { status = .offline }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retry = nil
            self.reconnectDelay = nextDelay(self.reconnectDelay)
            self.open()
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + reconnectDelay, execute: work)
    }

    private func open() {
        guard status != .refused, let link else { return }
        link.open()
        let work = DispatchWorkItem { [weak self] in
            guard let self, giveUpTry(self.status) else { return }
            self.link?.drop()
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now() + connectDeadline, execute: work)
    }

    private func save() { store.save(snapshot) }
    private var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private static func loadConfigPairing() -> Pairing? {
        let address = Bundle.main.object(forInfoDictionaryKey: "AGENT_ADDRESS") as! String
        let invite = Bundle.main.object(forInfoDictionaryKey: "INVITE_CODE") as! String
        guard !address.isEmpty else { return nil }
        precondition(address.hasPrefix("0x") && address.count == 66, "Set AGENT_ADDRESS in Config.xcconfig")
        return Pairing(agent: address, invite: invite.isEmpty ? nil : invite).afterConnected()
    }
}
