import Security
import UIKit
import SwiftUI
import XCTest
import WhatchaCore
@testable import Whatcha

final class ReleaseTests: XCTestCase {
    @MainActor func testManagementPasteClearsOnlyTheConnectedInvite() throws {
        let board = try XCTUnwrap(UIPasteboard.withUniqueName())
        defer { UIPasteboard.remove(withName: board.name) }
        let token = String(repeating: "x", count: 64)
        board.string = token
        let stale = board.changeCount
        board.string = "New copy"
        ManagementPaste.clear(board, ifUnchanged: stale)
        ManagementPaste.clear(board, ifUnchanged: nil)
        XCTAssertEqual(board.string, "New copy")
        board.string = token
        ManagementPaste.clear(board, ifUnchanged: board.changeCount)
        XCTAssertFalse(board.hasStrings)
        for value in [token, "管理口令：other", "家庭服务：https://example.invalid", "Mom\nDad"] {
            XCTAssertFalse(ManagementPaste.acceptsName(value, token: token))
        }
        XCTAssertTrue(ManagementPaste.acceptsName("妈妈", token: token))
    }

    @MainActor func testParentChatColorsFollowAppearance() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        for role in [FamilyDesign.paper, FamilyDesign.surface, FamilyDesign.well, FamilyDesign.text] {
            let color = UIColor(role)
            XCTAssertNotEqual(color.resolvedColor(with: light), color.resolvedColor(with: dark))
        }
    }

    func testLockedKeychainDoesNotCreateAReplacementIdentity() {
        XCTAssertThrowsError(try Identity.loadFromKeychain(read: { _, _ in errSecInteractionNotAllowed },
            write: { _ in XCTFail("Unexpected write"); return errSecSuccess })) {
            XCTAssertEqual($0 as? IdentityStorageError, .read(errSecInteractionNotAllowed))
        }
    }

    func testInvalidSeedDoesNotOverwriteExistingItem() {
        XCTAssertThrowsError(try Identity.loadFromKeychain(read: { _, result in
            result.pointee = Data([1]) as CFData
            return errSecSuccess
        }, write: { _ in XCTFail("Unexpected write"); return errSecSuccess })) {
            XCTAssertEqual($0 as? IdentityStorageError, .invalidSeed)
        }
    }

    func testWriteFailureAndRetryWithExistingIdentity() throws {
        XCTAssertThrowsError(try Identity.loadFromKeychain(read: { _, _ in errSecItemNotFound },
            write: { _ in errSecDuplicateItem })) {
            XCTAssertEqual($0 as? IdentityStorageError, .write(errSecDuplicateItem))
        }
        let saved = Identity()
        let restored = try Identity.loadFromKeychain(read: { _, result in
            result.pointee = saved.seed as CFData
            return errSecSuccess
        }, write: { _ in XCTFail("Unexpected write"); return errSecSuccess })
        XCTAssertEqual(restored.address, saved.address)
    }

    func testEnglishResourcesAreBundled() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(english.localizedString(forKey: "隐私政策", value: nil, table: nil), "Privacy policy")
        XCTAssertEqual(english.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist"), "Whatcha")
        for key in ["NSMicrophoneUsageDescription", "NSPhotoLibraryUsageDescription"] {
            XCTAssertNotEqual(english.localizedString(forKey: key, value: nil, table: "InfoPlist"), key)
        }
    }

    func testFamilyDataIsDeclaredForAppFunctionalityOnly() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let raw = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(raw as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let types = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        XCTAssertEqual(Set(types.compactMap { $0["NSPrivacyCollectedDataType"] as? String }),
                       Set(["EmailsOrTextMessages", "PhotosorVideos", "AudioData", "DeviceID"].map {
                           "NSPrivacyCollectedDataType" + $0
                       }))
        for type in types {
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeLinked"] as? Bool, true)
            XCTAssertEqual(type["NSPrivacyCollectedDataTypePurposes"] as? [String],
                           ["NSPrivacyCollectedDataTypePurposeAppFunctionality"])
        }
    }
}

extension ReleaseTests {
    func testPendingInviteDoesNotDuplicateOrReplacePairedPhones() {
        let rows = FamilyMember.rows([
            .init(id: "old", label: "Mom", paired: false),
            .init(id: "phone", label: "Mom", paired: true),
            .init(id: "tablet", label: "Mom", paired: true),
            .init(id: "latest", label: "Mom", paired: false)
        ])
        XCTAssertEqual(rows.map(\.id), ["phone", "tablet"])
        XCTAssertEqual(rows.compactMap { $0.pending?.id }, ["latest"])
    }
}

extension ReleaseTests {
    func testParentHistorySurvivesSessionChangeAndScopesPhotoIDs() throws {
        let data = Data("""
        {"members":[],"conversations":[
          {"id":"new","parent":"p","label":"Parent","messages":[{"id":"1","sender":"user","text":"Photo","hasPhoto":true}]},
          {"id":"other","parent":"q","label":"Parent","messages":[]},
          {"id":"old","parent":"p","label":"Parent","messages":[{"id":"1","sender":"user","text":"Question"}]}
        ]}
        """.utf8)
        let threads = try JSONDecoder().decode(FamilyOverview.self, from: data).threads
        XCTAssertEqual(threads.count, 2)
        XCTAssertEqual(threads.first?.messages.map(\.text), ["Question", "Photo"])
        XCTAssertEqual(threads.first?.messages.last?.sessionID, "new")
        XCTAssertEqual(threads.first?.messages.last?.hasPhoto, true)
    }
}

extension ReleaseTests {
    func testDirectOnlyConversationReplacesGreetingAndNewerParentMessageWins() throws {
        let saved = FamilyMember.Direct(text: "Hello", at: 10)
        let empty = FamilyConversation(id: "1", label: "Mom", messages: [], parent: "p")
        XCTAssertNil(empty.directPreview(saved: nil, recent: nil))
        XCTAssertEqual(empty.directPreview(saved: saved, recent: nil), "Hello")
        let host = FamilyConversation(id: "1", label: "Mom", messages: [
            .init(id: "2", sender: "user", text: "Hi", at: 20)
        ], parent: "p")
        XCTAssertNil(host.directPreview(saved: saved, recent: nil))
        XCTAssertEqual(host.directPreview(saved: saved, recent: .init(text: "Bye", at: 30)), "Bye")
    }

    func testUndatedHostRowsDoNotHideRepliesOrEraseKnownOrdering() {
        let unknown = FamilyConversation.Message(id: "current-prompt", sender: "user", text: "Hi", at: nil)
        let reply = FamilyMember.Direct(text: "On my way", at: 20)
        let thread = FamilyConversation(id: "1", label: "Mom", messages: [unknown], parent: "p")
        XCTAssertEqual(thread.directPreview(saved: reply, recent: nil), reply.text)
        XCTAssertEqual(thread.directPreview(saved: nil, recent: reply), reply.text)
        let photo = FamilyMember.Direct(text: "Photo", at: 19)
        XCTAssertEqual(thread.directPreview(saved: photo, recent: reply), reply.text)
        XCTAssertEqual(thread.directPreview(saved: reply, recent: photo), reply.text)
        XCTAssertEqual(thread.directPreview(saved: .init(text: "Photo", at: 20), recent: reply), reply.text)
        let later = FamilyConversation(id: "1", label: "Mom", messages: [
            .init(id: "msg-1", sender: "user", text: "Where?", at: 21), unknown
        ], parent: "p")
        XCTAssertNil(later.directPreview(saved: reply, recent: nil))
    }

    func testReminderToggleIsAvailableAfterFailure() {
        XCTAssertTrue(ReminderState.asking.busy)
        XCTAssertTrue(ReminderState.registering.busy)
        XCTAssertTrue(ReminderState.updating.busy)
        XCTAssertFalse(ReminderState.failed("offline").busy)
        XCTAssertFalse(ReminderState.enabled.busy)
        XCTAssertFalse(ReminderState.disabled.busy)
    }
}

extension ReleaseTests {
    func testOfflinePhotoUsesOriginalSessionAndPromptRevision() throws {
        let data = Data("""
        {"members":[],"conversations":[
          {"id":"new","parent":"p","label":"Mom","messages":[]},
          {"id":"old","parent":"p","label":"Mom","messages":[
            {"id":"current-prompt","sender":"user","text":"[照片]","hasPhoto":true,"mediaID":"revision"}
          ]}
        ]}
        """.utf8)
        let thread = try XCTUnwrap(JSONDecoder().decode(FamilyOverview.self, from: data).threads.first)
        let photo = try XCTUnwrap(thread.messages.first)
        XCTAssertEqual(photo.hasPhoto, true)
        XCTAssertEqual(photo.mediaQuery(in: thread.id), [
            URLQueryItem(name: "session", value: "old"),
            URLQueryItem(name: "id", value: "current-prompt"),
            URLQueryItem(name: "mediaID", value: "revision")
        ])
    }
}

extension ReleaseTests {
    func testAdminConnectionRequiresReceiptFromThisInstallation() throws {
        let id = UUID()
        let record = Data("""
        {"receipt":"\(id.uuidString)","connection":{"url":"https://family.invalid","token":"fake"}}
        """.utf8)
        XCTAssertNil(FamilyConnection.restore(record, receipt: nil))
        XCTAssertNil(FamilyConnection.restore(record, receipt: Data(UUID().uuidString.utf8)))
        let receipt = Data(id.uuidString.utf8)
        XCTAssertEqual(FamilyConnection.restore(record, receipt: receipt)?.token, "fake")
        XCTAssertNil(FamilyConnection.restore(Data(#"{"url":"https://family.invalid","token":"old"}"#.utf8), receipt: receipt))
    }

    func testReadMarkerTracksParentTurnsAcrossSessionsAndIgnoresAIReplies() {
        let first = FamilyConversation.Message(id: "msg-1", sender: "user", text: "Hello", at: 1, sessionID: "first")
        let ai = FamilyConversation.Message(id: "msg-2", sender: "agent", text: "Hi", at: 2)
        let next = FamilyConversation.Message(id: "msg-1", sender: "user", text: "Hello", at: 3, sessionID: "next")
        XCTAssertNil(FamilyConversation.lastParent(in: [ai]))
        XCTAssertEqual(FamilyConversation.lastParent(in: [first, ai]), first)
        XCTAssertEqual(FamilyConversation.lastParent(in: [first, ai, next]), next)
    }

    func testParentMessageCountIncludesAIAnsweredQuestionsWithoutCountingTheAI() throws {
        let overview = try JSONDecoder().decode(FamilyOverview.self, from: Data("""
        {"members":[],"handoffs":[],"conversations":[
          {"id":"older","label":"Mom","messages":[{"id":"m","sender":"user","text":"Home?"},
          {"id":"a","sender":"agent","text":"Yes"}]},
          {"id":"today","label":"Dad","messages":[{"id":"current-prompt","sender":"user","text":"Photo","hasPhoto":true}]}
        ]}
        """.utf8))
        XCTAssertEqual(overview.parentMessageCount, 2)
        XCTAssertEqual(overview.handoffs?.count, 0)
    }
}

extension ReleaseTests {
    @MainActor func testSecondInviteRecoversCommittedTicketWithoutRepeatingCreation() async throws {
        func message(_ byte: UInt8) -> String {
            let payload = Data(repeating: byte, count: 44).base64EncodedString().dropLast()
            return "孩子名字：Alex\n家庭消息：https://family.example\n#WC1.\(payload)#"
        }
        let first = try await ShareableInvite.create(name: "Mom", policy: .ai, previous: [], post: { path, _ in
            XCTAssertEqual(path, "family/invitations")
            return message(1)
        }, members: { XCTFail("Unexpected recovery"); return [] })
        let mom = FamilyMember(id: first.pendingID, label: "Mom", paired: false)
        let expected = try ShareableInvite(message: message(2), name: "Dad")
        var creates = 0
        let second = try await ShareableInvite.create(name: "Dad", policy: .direct, previous: [mom], post: { path, body in
            if path == "family/invitations" {
                creates += 1
                let values = try JSONSerialization.jsonObject(with: body) as? [String: Any]
                XCTAssertEqual(values?["no_ai"] as? Bool, true)
                throw URLError(.networkConnectionLost)
            }
            XCTAssertEqual(path, "family/invitation")
            XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: body), ["id": expected.pendingID])
            return message(2)
        }, members: {
            [mom, FamilyMember(id: "paired", label: "Dad", paired: true, pendingID: expected.pendingID)]
        })
        XCTAssertEqual(creates, 1)
        XCTAssertEqual(second.pendingID, expected.pendingID)
        XCTAssertNotEqual(first.pendingID, second.pendingID)
        XCTAssertEqual(second.name, "Dad")
        let third = try await ShareableInvite.create(name: "Aunt", policy: .ai, previous: [mom],
            post: { _, _ in message(3) }, members: { XCTFail("Unexpected recovery"); return [] })
        XCTAssertNotEqual(second.pendingID, third.pendingID)
    }

    @MainActor func testStorefrontObservesChanges() async {
        let storefront = FamilyStorefront(current: { "USA" }, updates: {
            AsyncStream { continuation in
                continuation.yield("CHN")
                continuation.finish()
            }
        })
        XCTAssertEqual(storefront.policy, .checking)
        await storefront.observe()
        XCTAssertEqual(storefront.policy, .direct)
    }
}
