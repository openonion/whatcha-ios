import Foundation

public struct Pairing: Codable, Equatable {
    public let agent: String
    public let invite: String?
    public private(set) var familyOrigin: URL?
    public private(set) var accepted: Bool = false
    public private(set) var refused: Bool = false
    public var relay: URL { URL(string: "wss://oo.openonion.ai")! }

    public init(agent: String, invite: String?) { self.agent = agent; self.invite = invite }

    private enum CodingKeys: String, CodingKey { case agent, invite, accepted, refused, familyOrigin }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        agent = try values.decode(String.self, forKey: .agent)
        invite = try values.decodeIfPresent(String.self, forKey: .invite)
        familyOrigin = try values.decodeIfPresent(URL.self, forKey: .familyOrigin)
        accepted = try values.decodeIfPresent(Bool.self, forKey: .accepted) ?? false
        refused = try values.decodeIfPresent(Bool.self, forKey: .refused) ?? false
    }

    public func afterConnected() -> Pairing {
        var pairing = self
        pairing.accepted = true
        return pairing
    }

    public func afterRefused() -> Pairing {
        var pairing = self
        if !accepted { pairing.refused = true }
        return pairing
    }

    public static func parse(_ text: String) -> Pairing? {
        guard !text.contains("管理口令："), text.components(separatedBy: "#WC1.").count == 2,
              let range = text.range(of: #"#WC1\.([A-Za-z0-9_-]{59})#"#, options: .regularExpression)
        else { return nil }
        let payload = text[range].dropFirst(5).dropLast()
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let bytes = Data(base64Encoded: payload + "="), bytes.count == 44 else { return nil }
        let token = bytes.suffix(12).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        var pairing = Pairing(agent: "0x" + bytes.prefix(32).hex, invite: token)
        let prefix = "家庭消息："
        // A missing legacy field is valid. A broken one silently loses direct replies.
        let endpoints = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("家庭消息") }
        if let line = endpoints.first {
            guard endpoints.count == 1, line.hasPrefix(prefix),
                  let origin = familyHTTPSOrigin(String(line.dropFirst(prefix.count))) else { return nil }
            pairing.familyOrigin = origin
        }
        return pairing
    }

    public static func childName(in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let prefix = "孩子名字："
            guard line.hasPrefix(prefix) else { continue }
            let name = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if (1...40).contains(name.count), name.unicodeScalars.allSatisfy({
                !CharacterSet.controlCharacters.contains($0)
            }) { return name }
        }
        return nil
    }
}

public func familyHTTPSOrigin(_ text: String) -> URL? {
    guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
          parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
          parts.path.isEmpty || parts.path == "/" else { return nil }
    return parts.url
}

/// A setup message sent privately to the child by their family service operator.
public struct FamilySetup: Equatable {
    public let origin: URL
    public let token: String

    public static func parse(_ text: String) -> Self? {
        let lines = text.split(whereSeparator: \.isNewline)
        func value(_ prefix: String) -> String? {
            lines.first(where: { $0.hasPrefix(prefix) }).map {
                $0.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            }
        }
        guard let endpoint = value("家庭服务："), let origin = familyHTTPSOrigin(endpoint),
              let token = value("管理口令："), (32...256).contains(token.utf8.count),
              token.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        return Self(origin: origin, token: token)
    }
}

public func canPastePairing(_ current: Pairing?, status: Status) -> Bool {
    current?.accepted != true
}

public func pairingAfterPaste(_ current: Pairing?, status: Status, text: String) -> Pairing? {
    guard canPastePairing(current, status: status), let parsed = Pairing.parse(text) else { return current }
    if parsed.agent == current?.agent && parsed.invite == current?.invite { return current }
    return parsed
}

public func pairingPasteHint(_ current: Pairing?, status: Status, text: String) -> String? {
    guard canPastePairing(current, status: status),
          pairingAfterPaste(current, status: status, text: text) == current else { return nil }
    if Pairing.parse(text) != nil && (current?.refused == true || status == .refused) {
        return "这条口令用过了，请孩子重新发一条"
    }
    if Pairing.parse(text) != nil { return "这条口令收到了，正在连接，请稍等" }
    if text.contains("管理口令：") {
        return "这是孩子的管理邀请，请孩子在「邀请家人」里生成家人口令。"
    }
    if text.contains("#WC1.") {
        return "邀请不完整或混有多条口令，请只复制一条完整的家人邀请。"
    }
    return "没找到口令。请复制孩子发来的整条邀请，再点「粘贴」。"
}

public struct PairingStore {
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func load() -> Pairing? {
        defaults.data(forKey: "pairing").flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
    }

    public func save(_ pairing: Pairing) {
        guard let data = try? JSONEncoder().encode(pairing) else { return }
        defaults.set(data, forKey: "pairing")
    }

    public func clear() { defaults.removeObject(forKey: "pairing") }

    public func pair(from text: String, status: Status = .unpaired) -> Pairing? {
        let current = load()
        guard canPastePairing(current, status: status) else { return current }
        guard Pairing.parse(text) != nil else { return nil }
        guard let pairing = pairingAfterPaste(current, status: status, text: text) else { return nil }
        save(pairing)
        return pairing
    }
}
