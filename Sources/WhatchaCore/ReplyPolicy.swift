import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ReplyPolicy: Equatable, Sendable {
    case checking, direct, ai

    public init(countryCode: String?) {
        guard let countryCode, !countryCode.isEmpty else { self = .checking; return }
        self = countryCode == "CHN" ? .direct : .ai
    }

    public enum Requirement: Equatable { case wait, consent, confirmDirect, send }

    public func requirement(consented: Bool) -> Requirement {
        switch self {
        case .checking: return .wait
        case .direct: return .confirmDirect
        case .ai: return consented ? .send : .consent
        }
    }

    public func visible(_ lines: [Line]) -> [Line] {
        guard self != .ai else { return lines }
        return lines.compactMap { line in
            guard line.fromParent || line.childSequence != nil else { return nil }
            var shown = line
            if shown.failure == .insufficientCredits {
                shown.failure = nil
                shown.delivery = .done
            }
            return shown
        }
    }

    public func receiving(_ reply: String, in lines: [Line], at now: Int64) -> [Line] {
        let acknowledged = lines.answerOldest()
        guard self == .ai, !reply.isEmpty else { return acknowledged }
        return acknowledged + [Line(fromParent: false, text: reply, at: now)]
    }

    public func invitationBody(label: String) throws -> Data {
        struct Invitation: Encodable { let label: String; let no_ai: Bool? }
        guard self != .checking else { throw URLError(.notConnectedToInternet) }
        return try JSONEncoder().encode(Invitation(label: label, no_ai: self == .direct ? true : nil))
    }
}

public struct AIConsent {
    private let defaults: UserDefaults
    private let key: String

    public init(agent: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        key = "familyAIConsent.v1." + agent
    }

    public var accepted: Bool { defaults.bool(forKey: key) }
    public func accept() { defaults.set(true, forKey: key) }
}

public extension Pairing {
    func directRequest(identity: Identity, now: Date = Date()) throws -> URLRequest {
        guard accepted, let origin = familyOrigin.flatMap({ familyHTTPSOrigin($0.absoluteString) })
        else { throw URLError(.badURL) }
        let timestamp = String(Int64(now.timeIntervalSince1970))
        let proof = "whatcha-no-ai-v1\n\(agent)\n\(identity.address)\n\(timestamp)"
        var request = URLRequest(url: origin.appendingPathComponent("family/no-ai"), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = Data()
        request.setValue(identity.address, forHTTPHeaderField: "X-Whatcha-Parent")
        request.setValue(timestamp, forHTTPHeaderField: "X-Whatcha-Time")
        request.setValue(identity.sign(Data(proof.utf8)), forHTTPHeaderField: "X-Whatcha-Signature")
        return request
    }

    static func confirmedDirect(status: Int?, data: Data) -> Bool {
        struct Receipt: Decodable { let no_ai: Bool }
        return status == 200 && (try? JSONDecoder().decode(Receipt.self, from: data))?.no_ai == true
    }
}
