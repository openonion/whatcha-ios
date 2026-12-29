import Foundation

public enum LinkEvent: Equatable {
    case connected(String, running: Bool, history: [HistoryItem])
    case profile(String), reply(String), error(String), rejected, refused
}

public struct LinkUpdate {
    public var event: LinkEvent?
    public var outgoing: String?
    public var close = false
}

public struct AgentProtocol {
    private enum FrameError: Error {
        case expectedObject
        case missingSessionID
    }

    let pairing: Pairing
    let wire: Wire
    private let requiresInvitation: Bool
    private var invitationValidated = false
    private var connectedBeforeInvitation: Frame?
    public private(set) var sessionID: String?

    public init(pairing: Pairing, wire: Wire, sessionID: String? = nil, requiresInvitation: Bool = false) {
        self.pairing = pairing
        self.wire = wire
        self.sessionID = sessionID
        self.requiresInvitation = requiresInvitation
    }
    public func opened() -> String { wire.connect(sessionID) }

    public mutating func socketOpened() -> String {
        connectedBeforeInvitation = nil
        return opened()
    }
    public mutating func receive(_ text: String) throws -> LinkUpdate {
        guard let frame = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? Frame else {
            throw FrameError.expectedObject
        }
        switch frame["type"] as? String {
        case "CONNECTED":
            if requiresInvitation && !invitationValidated {
                guard let invite = pairing.invite else { return refused() }
                connectedBeforeInvitation = frame
                return LinkUpdate(outgoing: wire.onboard(invite))
            }
            return try connected(frame)
        case "ONBOARD_SUCCESS":
            invitationValidated = true
            if let connectedFrame = connectedBeforeInvitation {
                connectedBeforeInvitation = nil
                return try connected(connectedFrame)
            }
            return LinkUpdate()
        case "ONBOARD_REQUIRED":
            guard let invite = pairing.invite else { return refused() }
            return LinkUpdate(outgoing: wire.onboard(invite))
        case "AGENT_PROFILE":
            return LinkUpdate(event: (frame["name"] as? String).map(LinkEvent.profile))
        case "PING": return LinkUpdate(outgoing: wire.pong())
        case "OUTPUT": return LinkUpdate(event: .reply(frame["result"] as? String ?? ""))
        case "ERROR":
            for key in ["code", "status", "status_code"] {
                if frame[key] as? Int == 402 || frame[key] as? String == "402" {
                    return error("Insufficient credits")
                }
            }
            return error(frame["message"] as? String ?? "")
        default: return LinkUpdate()
        }
    }

    private mutating func connected(_ frame: Frame) throws -> LinkUpdate {
        guard let connectedSessionID = frame["session_id"] as? String ?? sessionID else {
            throw FrameError.missingSessionID
        }
        sessionID = connectedSessionID
        let items = (frame["chat_items"] as? [Frame] ?? []).filter {
            $0["type"] as? String == "user" || $0["type"] as? String == "agent"
        }.map { HistoryItem($0["type"] as? String == "user", $0["content"] as? String ?? "") }
        return LinkUpdate(event: .connected(connectedSessionID, running: frame["status"] as? String == "running", history: items))
    }

    private func error(_ message: String) -> LinkUpdate {
        if message.hasPrefix("Invalid invite code") { return refused() }
        if message.hasPrefix("authenticate first") {
            return LinkUpdate(event: .rejected, outgoing: opened())
        }
        return LinkUpdate(event: .error(message))
    }

    private func refused() -> LinkUpdate { LinkUpdate(event: .refused, close: true) }
}
