import XCTest
@testable import WhatchaCore

final class ConversationTests: XCTestCase {
    func testLegacyAndEnglishPhotoTokensFollowTheReaderLanguage() {
        for token in ["[照片]", "[Photo]"] {
            XCTAssertEqual(ChatAttachment.localizedText(token, photoPrompt: "[Photo]"), "[Photo]")
            XCTAssertEqual(ChatAttachment.localizedText(token, photoPrompt: "[照片]"), "[照片]")
        }
        XCTAssertEqual(ChatAttachment.localizedText("Look [照片]", photoPrompt: "[Photo]"), "Look [照片]")
    }

    func testDirectAttachmentsSurviveReplayAndStorage() throws {
        let payload = """
        {"messages":[
          {"id":"07e48dbf-d766-4f11-b39c-8162061afa01","sequence":5,"text":"Photo","at":20,
           "media":{"kind":"photo","data":"/9j/"}},
          {"id":"07e48dbf-d766-4f11-b39c-8162061afa02","sequence":6,"text":"Voice","at":21,
           "media":{"kind":"voice","data":"AAAAAGZ0eXA=","seconds":3}}
        ]}
        """
        let page = try JSONDecoder().decode(ChildMessagePage.self, from: Data(payload.utf8))
        let lines = [Line]().addingChildMessages(page.messages)
        XCTAssertEqual(lines.addingChildMessages(page.messages), lines)
        XCTAssertEqual(lines.first?.attachment, .photo(Data([255, 216, 255])))
        XCTAssertEqual(lines.last?.attachment, .voice(Data(base64Encoded: "AAAAAGZ0eXA=")!, seconds: 3))
        for message in page.messages {
            let media = try XCTUnwrap(message.media)
            let encoded = try JSONEncoder().encode(FamilyMedia(media.attachment))
            XCTAssertEqual(try JSONDecoder().decode(FamilyMedia.self, from: encoded), media)
        }
        XCTAssertEqual(try JSONDecoder().decode([Line].self, from: JSONEncoder().encode(lines)), lines)
    }

    func testManualRepliesKeepSourceAndOrderAfterReplay() throws {
        let payload = """
        {"messages":[{"id":"07e48dbf-d766-4f11-b39c-8162061afa01","sequence":5,"text":"我到了","at":20}]}
        """
        let page = try JSONDecoder().decode(ChildMessagePage.self, from: Data(payload.utf8))
        let chat = [Line(fromParent: true, text: "到了吗", at: 10),
                    Line(fromParent: false, text: "我到了", at: 30)]
        let joined = chat.addingChildMessages(page.messages)
        XCTAssertEqual(joined.map(\.childSequence), [nil, 5, nil])
        XCTAssertEqual(joined.childCursor, 5)
        XCTAssertEqual(joined.addingChildMessages(page.messages), joined)
        let saved = try JSONEncoder().encode(joined)
        XCTAssertEqual(try JSONDecoder().decode([Line].self, from: saved), joined)
    }

    private func asked(_ text: String, _ delivery: Delivery) -> Line {
        Line(fromParent: true, text: text, at: 0, delivery: delivery)
    }
    private func asked(_ delivery: Delivery) -> Line { asked("在干嘛", delivery) }
    private let history = [HistoryItem(true, "吃了吗"), HistoryItem(false, "不知道"),
                           HistoryItem(true, "在干嘛"), HistoryItem(false, "在改软件")]

    func testSecondQuestionWaits() {
        XCTAssertNil([asked(.sent), asked("b", .queued)].nextToSend())
    }
    func testFirstQueuedGoesNext() {
        XCTAssertEqual([asked(.done), asked("b", .queued), asked("c", .queued)].nextToSend()?.text, "b")
    }
    func testNothingWaiting() { XCTAssertNil([asked(.done), asked(.failed)].nextToSend()) }
    func testReplyAnswersOldestSent() {
        XCTAssertEqual([asked(.sent), asked("b", .sent)].answerOldest().map(\.delivery), [.done, .sent])
    }
    func testRejectionRequeuesOnlySent() {
        XCTAssertEqual([asked(.done), asked(.failed), asked(.sent)].requeueSent().map(\.delivery), [.done, .failed, .queued])
    }
    func testMarksOnlySelectedLine() {
        let lines = [asked(.queued), asked(.queued)]
        XCTAssertEqual(lines.markSent(lines[1]).map(\.delivery), [.queued, .sent])
    }
    func testFailureMarksOldestSent() {
        XCTAssertEqual([asked(.sent), asked(.queued)].failOldest("boom").map(\.delivery), [.failed, .queued])
    }
    func testEmptyRelayErrorChangesNothing() {
        let lines = [asked(.sent)]
        XCTAssertEqual(lines.failOldest(""), lines)
    }
    func testErrorWithoutSentChangesNothing() {
        let lines = [asked(.done)]
        XCTAssertEqual(lines.failOldest("boom"), lines)
    }
    func testRetryInPlace() {
        let lines = [asked(.failed), asked("b", .sent)]
        XCTAssertEqual(lines.retry(lines[0]).map(\.delivery), [.queued, .sent])
    }
    func testOnlyFailureCanRetry() {
        let lines = [asked(.done)]
        XCTAssertEqual(lines.retry(lines[0]), lines)
    }
    func testSuccessfulResendClearsFailure() {
        let failed = [asked(.sent)].failOldest("boom")
        let queued = failed.retry(failed[0])
        XCTAssertEqual(queued.markSent(queued[0]).answerOldest()[0].delivery, .done)
    }
    func testStillRunningKeepsWaiting() {
        let lines = [asked(.sent)]
        XCTAssertEqual(lines.afterReconnect(agentRunning: true, history: history, now: 5), lines)
    }
    func testIdleWithoutAnswerRequeues() {
        XCTAssertEqual([asked(.sent)].afterReconnect(agentRunning: false, history: [], now: 5)[0].delivery, .queued)
    }
    func testStoredAnswerIsShownWithoutResending() {
        let after = [asked(.sent)].afterReconnect(agentRunning: false, history: history, now: 5)
        XCTAssertEqual(after.map(\.delivery), [.done, .done])
        XCTAssertEqual(after.last?.text, "在改软件")
        XCTAssertEqual(after.last?.at, 5)
        XCTAssertNil(after.nextToSend())
    }
    func testNeverArrivedIsAskedAgain() {
        XCTAssertEqual([asked("忙吗", .sent)].afterReconnect(agentRunning: false, history: history, now: 5)[0].delivery, .queued)
    }
    func testIdenticalQuestionDoesNotReuseOldAnswer() {
        let lines = [asked(.done), Line(fromParent: false, text: "在改软件", at: 1), asked(.sent)]
        let after = lines.afterReconnect(agentRunning: false, history: history, now: 5)
        XCTAssertEqual(after.count, 3)
        XCTAssertEqual(after.last?.delivery, .queued)
    }
    func testNewTurnCanRepeatThePreviousAnswer() {
        let answer = Line(fromParent: false, text: "在改软件", at: 1)
        let lines = [asked(.done), answer, asked(.sent)]
        let items = [HistoryItem(true, "在干嘛"), HistoryItem(false, answer.text),
                     HistoryItem(true, "在干嘛"), HistoryItem(false, answer.text)]
        let after = lines.afterReconnect(agentRunning: false, history: items, now: 5)
        XCTAssertEqual(after.count, 4)
        XCTAssertEqual(after[2].delivery, .done)
        XCTAssertEqual(after.last?.text, answer.text)
        XCTAssertNil(after.nextToSend())
        XCTAssertEqual(after.afterReconnect(agentRunning: false, history: items, now: 6), after)
    }
    func testDifferentQuestionCanReceiveTheSameAnswer() {
        let answer = Line(fromParent: false, text: "在改软件", at: 1)
        let lines = [asked("忙什么", .done), answer, asked(.sent)]
        let items = [HistoryItem(true, "忙什么"), HistoryItem(false, answer.text),
                     HistoryItem(true, "在干嘛"), HistoryItem(false, answer.text)]
        let after = lines.afterReconnect(agentRunning: false, history: items, now: 5)
        XCTAssertEqual(after.count, 4)
        XCTAssertEqual(after[2].delivery, .done)
        XCTAssertEqual(after.last?.text, answer.text)
        XCTAssertNil(after.nextToSend())
    }
    func testFailedRunIsAskedAgain() {
        XCTAssertEqual([asked(.sent)].afterReconnect(agentRunning: false, history: Array(history.dropLast()), now: 5)[0].delivery, .queued)
    }
    func testReconnectLeavesFailedForParent() {
        XCTAssertEqual([asked(.failed), asked(.sent)].afterReconnect(agentRunning: false, history: [], now: 5).map(\.delivery), [.failed, .queued])
    }
    func testUsesLastAgentItemAfterLastQuestion() {
        let items = history + [HistoryItem(false, "改好了")]
        XCTAssertEqual([asked(.sent)].afterReconnect(agentRunning: false, history: items, now: 5).last?.text, "改好了")
    }
    func testHistoryRoundTripKeepsDeliveryAndIdentity() throws {
        let lines = [asked(.failed), asked(.sent)]
        XCTAssertEqual(try JSONDecoder().decode([Line].self, from: JSONEncoder().encode(lines)), lines)
    }
}

extension ConversationTests {
    func testCreditFailureStoresOnlyReasonAndClearsOnDirectReplyInEitherOrder() throws {
        let question = asked(.sent)
        let failed = [question].failOldest("HTTP 402 private-provider-details")
        XCTAssertEqual(failed.first?.failure, .insufficientCredits)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(failed), as: UTF8.self).contains("private-provider"))
        XCTAssertNil(failed.retry(failed[0]).first?.failure)
        let reply = ChildMessage(id: UUID(), sequence: 1, text: "Here", at: 5)
        let later = Line(fromParent: true, text: "Next", at: 6, delivery: .failed)
        let answered = (failed + [later]).addingChildMessages([reply])
        XCTAssertEqual(answered.map(\.delivery), [.done, .done, .failed])
        XCTAssertNil(answered.first?.failure)
        let lateError = [question].addingChildMessages([reply]).failOldest("Insufficient credits")
        XCTAssertEqual(lateError.first?.delivery, .done)
        XCTAssertNil([question].failOldest("HTTP 500").first?.failure)
    }
}
