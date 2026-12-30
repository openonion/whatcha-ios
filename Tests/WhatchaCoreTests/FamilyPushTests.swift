import XCTest
import WhatchaCore

final class FamilyPushTests: XCTestCase {
    private let chats: [(id: String, parent: String?)] = [("a", "mom"), ("b", "dad")]

    func testTargetedAlertOpensRequestedConversationEvenWithOtherPendingMessages() {
        for key in ["conversation_id", "conversationId", "conversationID", "session_id", "conversation"] {
            let push = FamilyPush(userInfo: ["whatcha": "handoffs", key: "b", "parent": "mom"])
            XCTAssertEqual(push, .conversation("b"))
            XCTAssertEqual(push?.conversationID(in: chats, pendingParents: ["mom"]), "b")
        }
    }

    func testParentCanOpenPairedMemberWithoutHistory() {
        let push = FamilyPush(userInfo: ["whatcha": "conversation", "parent": "dad"])
        XCTAssertEqual(push?.conversationID(in: [("member-dad", "dad")], pendingParents: []), "member-dad")
    }

    func testLegacyAlertRequiresOneUnambiguousSenderAndChat() throws {
        let push = try XCTUnwrap(FamilyPush(userInfo: ["whatcha": "handoffs"]))
        XCTAssertEqual(push.conversationID(in: chats, pendingParents: ["dad", "dad"]), "b")
        XCTAssertNil(push.conversationID(in: chats, pendingParents: ["mom", "dad"]))
        XCTAssertNil(push.conversationID(in: chats, pendingParents: []))
        XCTAssertNil(push.conversationID(in: chats + [("c", "mom")], pendingParents: ["mom"]))
    }

    func testInvalidOrStaleTargetNeverFallsThroughToAnotherFamilyMember() throws {
        for value: Any in ["  ", 42, "removed", NSNull()] {
            let push = try XCTUnwrap(FamilyPush(userInfo: ["whatcha": "handoffs", "conversation_id": value]))
            XCTAssertNil(push.conversationID(in: chats, pendingParents: ["mom"]))
        }
    }

    func testUnrelatedPushDoesNotNavigate() {
        XCTAssertNil(FamilyPush(userInfo: ["conversation_id": "a"]))
        XCTAssertNil(FamilyPush(userInfo: ["whatcha": "other", "parent": "dad"]))
    }
}
