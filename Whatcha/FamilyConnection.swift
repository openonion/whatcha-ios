import CryptoKit
import Foundation
import Security

struct FamilyMember: Decodable, Identifiable {
    let id: String
    let label: String
    let paired: Bool
    var pendingID: String?
    struct Direct: Decodable {
        let text: String
        let at: Int64
    }
    var lastDirect: Direct?

    var pending: FamilyMember? {
        pendingID.map { FamilyMember(id: $0, label: label, paired: false) }
    }

    // Older services send paired phones and unused tickets as separate rows.
    static func rows(_ members: [FamilyMember]) -> [FamilyMember] {
        var pending = [String: FamilyMember]()
        for member in members where !member.paired { pending[member.label] = member }
        var rows = members.filter(\.paired)
        for index in rows.indices {
            let ticket = pending.removeValue(forKey: rows[index].label)
            if rows[index].pendingID == nil { rows[index].pendingID = ticket?.id }
        }
        return rows + members.filter { pending[$0.label]?.id == $0.id }
    }
}

struct FamilyConversation: Decodable, Identifiable, Hashable {
    struct Message: Decodable, Identifiable, Hashable {
        let id: String
        let sender: String
        let text: String
        let at: Int64?
        var hasPhoto: Bool?
        var hasVoice: Bool?
        var mediaID: String?
        var sessionID: String?

        // A failed turn can reuse current-prompt between the list and the download.
        func mediaQuery(in conversation: String) -> [URLQueryItem] {
            var items = [URLQueryItem(name: "session", value: sessionID ?? conversation),
                         URLQueryItem(name: "id", value: id)]
            if let mediaID { items.append(URLQueryItem(name: "mediaID", value: mediaID)) }
            return items
        }
    }

    let id: String
    let label: String
    let messages: [Message]
    let parent: String?

    // Only parent turns affect unread state. The session and media revision
    // distinguish reused message slots, including a failed current prompt.
    static func lastParent(in messages: [Message]) -> Message? {
        messages.last { $0.sender == "user" }
    }

    func directPreview(saved: FamilyMember.Direct?, recent: FamilyMember.Direct?) -> String? {
        guard let reply = [recent, saved].compactMap({ $0 }).max(by: { $0.at < $1.at }) else { return nil }
        // An undated Host row cannot establish that it followed the child’s reply.
        if messages.contains(where: { message in message.at.map { $0 > reply.at } ?? false }) { return nil }
        return reply.text
    }
}

struct FamilyOverview: Decodable {
    let members: [FamilyMember]
    let conversations: [FamilyConversation]
    var handoffs: [Handoff]?

    // The Host returns newest sessions first. A phone can reconnect with a
    // new session ID while the child still has the previous conversation open.
    var threads: [FamilyConversation] {
        var seen = Set<String>()
        return conversations.compactMap { conversation in
            guard let parent = conversation.parent else { return conversation }
            guard seen.insert(parent).inserted else { return nil }
            let messages = conversations.reversed().filter { $0.parent == parent }.flatMap { session in
                session.messages.map { message in
                    var scoped = message
                    scoped.sessionID = session.id
                    return scoped
                }
            }
            return FamilyConversation(id: conversation.id, label: conversation.label,
                                      messages: messages, parent: parent)
        }
    }

    var parentMessageCount: Int {
        conversations.reduce(0) { count, thread in
            count + thread.messages.filter { $0.sender == "user" }.count
        }
    }

    struct Handoff: Decodable, Identifiable {
        let id: Int64
        let parent: String
        let text: String
    }
}

enum ReminderState: Equatable {
    case idle, asking, registering, updating, enabled, disabled, failed(String)

    var busy: Bool {
        switch self {
        case .asking, .registering, .updating: return true
        default: return false
        }
    }
}

enum FamilyRequestError: Error { case unauthorized }

struct FamilyConnection: Codable {
    let url: URL
    let token: String

    private static var key: [String: String] {
        var account = "connection"
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uitest-role-picker") {
            account = ProcessInfo.processInfo.environment["WHATCHA_TEST_CHILD_CONNECTION"] ?? "test-picker"
        }
        #endif
        return [
            kSecClass as String: kSecClassGenericPassword as String,
            kSecAttrService as String: "ai.openonion.whatcha.family",
            kSecAttrAccount as String: account
        ]
    }

    // Keychain entries may survive uninstall. A separate random receipt stays
    // in the app container and is never included in backups.
    private struct Saved: Codable {
        let receipt: UUID
        let connection: FamilyConnection
    }

    private static var receiptURL: URL {
        let account = key[kSecAttrAccount as String] ?? "connection"
        let digest = SHA256.hash(data: Data(account.utf8)).map { String(format: "%02x", $0) }.joined()
        return URL.applicationSupportDirectory.appending(path: "FamilyAdmin-" + digest)
    }

    static func restore(_ data: Data, receipt: Data?) -> Self? {
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data),
              receipt == Data(saved.receipt.uuidString.utf8) else { return nil }
        return saved.connection
    }

    static func load() -> Self? {
        var query: [String: Any] = key
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return restore(data, receipt: try? Data(contentsOf: receiptURL))
    }

    func save() throws {
        let receipt = UUID()
        var file = Self.receiptURL
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(receipt.uuidString.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try file.setResourceValues(attributes)
        let data = try JSONEncoder().encode(Saved(receipt: receipt, connection: self))
        var status = SecItemUpdate(Self.key as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var entry: [String: Any] = Self.key
            entry[kSecValueData as String] = data
            entry[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(entry as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
    }

    static func remove() -> Bool {
        do {
            if FileManager.default.fileExists(atPath: receiptURL.path) { try FileManager.default.removeItem(at: receiptURL) }
        } catch { return false }
        let status = SecItemDelete(key as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    func request<T: Decodable>(_ path: String, query: [URLQueryItem] = [], body: Data? = nil) async throws -> T {
        var parts = URLComponents(url: url.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { parts?.queryItems = query }
        guard let requestURL = parts?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: requestURL, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let session = URLSession(configuration: .ephemeral, delegate: FamilyRequestDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if response.statusCode == 401 { throw FamilyRequestError.unauthorized }
        guard (200..<300).contains(response.statusCode) else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

final class FamilyRequestDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
