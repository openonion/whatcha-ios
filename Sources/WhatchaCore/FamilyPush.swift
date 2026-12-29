import Foundation

public enum FamilyPush: Equatable, Sendable {
    case conversation(String)
    case parent(String)
    case handoffs
    case inbox

    public init?(userInfo: [AnyHashable: Any]) {
        guard let kind = userInfo["whatcha"] as? String,
              kind == "handoffs" || kind == "conversation" else { return nil }

        // The family API exposes the host session ID as conversation.id.
        for key in ["conversation_id", "conversationId", "conversationID", "session_id", "conversation", "parent"] {
            guard let value = userInfo[key] else { continue }
            guard let id = value as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self = .inbox
                return
            }
            self = key == "parent" ? .parent(id) : .conversation(id)
            return
        }
        self = kind == "handoffs" ? .handoffs : .inbox
    }

    /// Resolve only against the connected family's refreshed data. Nil opens the inbox.
    public func conversationID(in conversations: [(id: String, parent: String?)],
                               pendingParents: [String]) -> String? {
        let parent: String
        switch self {
        case .conversation(let id):
            return conversations.first { $0.id == id }?.id
        case .parent(let id):
            parent = id
        case .handoffs:
            // Older alerts are collapsed across the whole family and contain no ID.
            guard let first = pendingParents.first, pendingParents.allSatisfy({ $0 == first }) else { return nil }
            parent = first
        case .inbox:
            return nil
        }
        let matches = conversations.filter { $0.parent == parent }
        return matches.count == 1 ? matches.first?.id : nil
    }
}
