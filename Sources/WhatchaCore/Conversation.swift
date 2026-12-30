import Foundation

public enum Delivery: String, Codable { case queued, sent, done, failed }

public struct Line: Codable, Equatable, Identifiable {
    public var id = UUID()
    public var fromParent: Bool
    public var text: String
    public var at: Int64
    public var delivery: Delivery = .done
    public enum Failure: String, Codable { case insufficientCredits, notSent }
    public var failure: Failure?
    // Preserve a restricted send across relaunches and storefront changes.
    public var requiresDirect: Bool?
    public var childSequence: Int64?
    public var attachment: ChatAttachment?

    public init(fromParent: Bool, text: String, at: Int64, delivery: Delivery = .done,
                attachment: ChatAttachment? = nil) {
        self.fromParent = fromParent
        self.text = text
        self.at = at
        self.delivery = delivery
        self.attachment = attachment
    }
}

public enum ChatAttachment: Codable, Equatable {
    case photo(Data)
    case voice(Data, seconds: Int)

    // Stored conversations and older family services use the Chinese token.
    public static func isPhotoPrompt(_ text: String) -> Bool {
        text == "[照片]" || text == "[Photo]"
    }

    public static func localizedText(_ text: String, photoPrompt: String = NSLocalizedString(
        "[照片]", comment: "Photo message placeholder"
    )) -> String {
        isPhotoPrompt(text) ? photoPrompt : text
    }

    public var prompt: String {
        switch self {
        case .photo: Self.localizedText("[照片]")
        case .voice(_, let seconds): "[语音 \(seconds)秒]"
        }
    }
}

public struct FamilyMedia: Codable, Equatable {
    public enum Kind: String, Codable { case photo, voice }
    public let kind: Kind
    public let data: Data
    public let seconds: Int?

    public init(_ attachment: ChatAttachment) {
        switch attachment {
        case .photo(let bytes): kind = .photo; data = bytes; seconds = nil
        case .voice(let bytes, let duration): kind = .voice; data = bytes; seconds = duration
        }
    }

    public var attachment: ChatAttachment {
        kind == .photo ? .photo(data) : .voice(data, seconds: seconds ?? 0)
    }
}

public struct ChildMessage: Decodable, Equatable, Identifiable {
    public let id: UUID
    public let sequence: Int64
    public let text: String
    public let at: Int64
    public var media: FamilyMedia?
}

public struct ChildMessagePage: Decodable {
    public let messages: [ChildMessage]
}

public struct HistoryItem: Equatable {
    public var fromParent: Bool
    public var text: String
    public init(_ fromParent: Bool, _ text: String) {
        self.fromParent = fromParent
        self.text = text
    }
}

public let agentFailed = "家庭电脑暂时无法代答，孩子仍可能收到消息。请稍后重试。"

// The host accepts one INPUT per turn; replies have no message ID.
public extension Array where Element == Line {
    var childCursor: Int64 { compactMap(\.childSequence).max() ?? 0 }

    func addingChildMessages(_ messages: [ChildMessage]) -> [Line] {
        var cursor = childCursor
        var combined = self
        for message in messages.sorted(by: { $0.sequence < $1.sequence }) where message.sequence > cursor {
            var line = Line(fromParent: false, text: message.text, at: message.at)
            line.attachment = message.media?.attachment
            line.id = message.id
            line.childSequence = message.sequence
            let index = combined.lastIndex(where: { $0.at <= message.at }).map { $0 + 1 } ?? 0
            combined.insert(line, at: index)
            cursor = message.sequence
        }
        return combined.clearingAnsweredFailures()
    }

    // Direct replies have no question ID. Only dismiss failures at or before
    // a confirmed child reply, including a late error for an answered turn.
    func clearingAnsweredFailures() -> [Line] {
        guard let latest = last(where: { $0.childSequence != nil })?.at else { return self }
        return map { line in
            guard line.fromParent, line.delivery == .failed, line.at <= latest else { return line }
            var answered = line
            answered.delivery = .done
            answered.failure = nil
            return answered
        }
    }

    func nextToSend() -> Line? {
        contains { $0.delivery == .sent } ? nil : first { $0.delivery == .queued }
    }

    func answerOldest() -> [Line] {
        guard let line = first(where: { $0.delivery == .sent }) else { return self }
        return changing(line, to: .done)
    }

    func requeueSent() -> [Line] {
        map { line in
            var next = line
            if next.delivery == .sent { next.delivery = .queued }
            return next
        }
    }

    func markSent(_ line: Line) -> [Line] { changing(line, to: .sent) }

    func failOldest(_ message: String) -> [Line] {
        guard !message.isEmpty, let line = first(where: { $0.delivery == .sent }) else { return self }
        let text = message.lowercased()
        let credits = text.contains("insufficient credits") || text.contains("insufficient balance")
            || text.contains("余额不足") || text.range(of: #"\b402\b"#, options: .regularExpression) != nil
        var failed = changing(line, to: .failed)
        if credits, let index = failed.firstIndex(where: { $0.id == line.id }) {
            failed[index].failure = .insufficientCredits
        }
        return failed.clearingAnsweredFailures()
    }

    func retry(_ line: Line) -> [Line] {
        line.delivery == .failed ? changing(line, to: .queued) : self
    }

    func afterReconnect(agentRunning: Bool, history: [HistoryItem], now: Int64) -> [Line] {
        if agentRunning { return self }
        guard let answer = answerIn(history) else { return requeueSent() }
        return answerOldest() + [Line(fromParent: false, text: answer, at: now)]
    }

    private func answerIn(_ history: [HistoryItem]) -> String? {
        guard let waiting = first(where: { $0.delivery == .sent }),
              let asked = history.lastIndex(where: { $0.fromParent }),
              history[asked].text == waiting.text,
              let answer = history.dropFirst(asked + 1).last?.text else { return nil }
        if answer == last(where: { !$0.fromParent && $0.childSequence == nil })?.text {
            // Equal reply text does not identify a turn: the demo and real agents
            // can answer multiple questions identically. Require a newer question
            // occurrence before recovering an otherwise indistinguishable reply.
            let remoteQuestions = history.filter { $0.fromParent && $0.text == waiting.text }.count
            let completedQuestions = filter {
                $0.fromParent && $0.delivery == .done && $0.text == waiting.text
            }.count
            guard remoteQuestions > completedQuestions else { return nil }
        }
        return answer
    }

    private func changing(_ selected: Line, to delivery: Delivery) -> [Line] {
        map { line in
            var next = line
            if next.id == selected.id {
                next.delivery = delivery
                next.failure = nil
            }
            return next
        }
    }
}
