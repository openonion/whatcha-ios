import CryptoKit
import XCTest
@testable import WhatchaCore

final class PairingTests: XCTestCase {
    private let code = "#WC1.AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8gISIjJCUmJygpKis#"
    private let expected = Pairing(
        agent: "0x000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
        invite: "ICEiIyQlJicoKSor")

    func testChildNameFromSharedInvitation() {
        XCTAssertEqual(Pairing.childName(in: "孩子名字： 小雨 \n家人口令"), "小雨")
        XCTAssertNil(Pairing.childName(in: "只有口令"))
        XCTAssertNil(Pairing.childName(in: "孩子名字：" + String(repeating: "雨", count: 41)))
    }

    func testFamilyMessagesOriginIsLimitedToHTTPSOrigin() {
        XCTAssertEqual(Pairing.parse("家庭消息：https://family.example\n" + code)?.familyOrigin?.host, "family.example")
        for unsafe in ["http://family.example", "https://user@family.example", "https://family.example/path"] {
            XCTAssertNil(Pairing.parse("家庭消息：\(unsafe)\n" + code))
        }
    }

    func testDoNotMixInvitationsOrLoseDirectReplies() {
        let origin = "家庭消息：https://family.example\n"
        XCTAssertNil(Pairing.parse(origin + code + "\n" + code))
        XCTAssertNil(Pairing.parse(origin + origin + code))
        XCTAssertNil(Pairing.parse("家庭消息：\n" + code))
        XCTAssertEqual(Pairing.parse("  " + origin + code)?.familyOrigin?.host, "family.example")
        XCTAssertEqual(pairingPasteHint(nil, status: .unpaired, text: "管理口令：abc"),
                       "这是孩子的管理邀请，请孩子在「邀请家人」里生成家人邀请。")
    }

    func testPrivateManagementInviteRequiresTLSAndValidToken() {
        let token = String(repeating: "a", count: 32)
        let invite = "在干嘛 · 管理邀请\n家庭服务：https://family.example\n管理口令：\(token)"
        XCTAssertEqual(FamilySetup.parse(invite)?.origin.host, "family.example")
        XCTAssertEqual(FamilySetup.parse(invite)?.token, token)
        XCTAssertNil(FamilySetup.parse(invite.replacingOccurrences(of: "https:", with: "http:")))
        XCTAssertNil(FamilySetup.parse(invite.replacingOccurrences(of: token, with: "missing")))
        XCTAssertNil(FamilySetup.parse(code))
    }

    func testValidCodeDecodesAddressAndToken() throws {
        let pairing = try XCTUnwrap(Pairing.parse(code))
        XCTAssertEqual(pairing, expected)
        XCTAssertEqual(pairing.relay.absoluteString, "wss://oo.openonion.ai")
    }

    func testFindsCodeWrappedInWeChatText() {
        XCTAssertEqual(Pairing.parse("💬「在干嘛」家人口令 \(code)\n长按这条消息，点「复制」，再打开「在干嘛」"), expected)
    }

    func testWrongLengthsAreNotCodes() {
        XCTAssertNil(Pairing.parse(code.replacingOccurrences(of: "Kis#", with: "Ki#")))
        XCTAssertNil(Pairing.parse(code.replacingOccurrences(of: "Kis#", with: "KisA#")))
    }

    func testWrongPrefixesAreNotCodes() {
        for prefix in ["WC2", "wc1", "WC", "WC11"] {
            XCTAssertNil(Pairing.parse(code.replacingOccurrences(of: "WC1", with: prefix)))
        }
    }

    func testRequiresBase64URLWithoutPaddingAndClosingMarker() {
        XCTAssertNil(Pairing.parse(code.replacingOccurrences(of: "AAEC", with: "+/EC")))
        XCTAssertNil(Pairing.parse(code.replacingOccurrences(of: "Kis#", with: "Kis=#")))
        XCTAssertNil(Pairing.parse(String(code.dropLast())))
        XCTAssertNil(Pairing.parse("普通微信消息"))
    }

    func testBase64URLAlphabet() {
        XCTAssertEqual(Pairing.parse("#WC1." + String(repeating: "_", count: 58) + "8#"),
                       Pairing(agent: "0x" + String(repeating: "ff", count: 32),
                               invite: String(repeating: "_", count: 16)))
        XCTAssertEqual(Pairing.parse("#WC1." + String(repeating: "-", count: 58) + "8#")?.invite,
                       String(repeating: "v", count: 16))
    }

    func testAcceptedPairingPersistsAndLaterCodeCannotReplaceIt() {
        withDefaults { defaults, suite in
            let store = PairingStore(defaults: defaults)
            XCTAssertNil(store.load())
            XCTAssertEqual(store.pair(from: code), expected)
            let accepted = expected.afterConnected()
            store.save(accepted)
            let reopened = PairingStore(defaults: UserDefaults(suiteName: suite)!)
            XCTAssertTrue(reopened.load()!.accepted)
            XCTAssertEqual(reopened.load(), accepted)
            let later = "#WC1." + String(repeating: "A", count: 59) + "#"
            XCTAssertEqual(reopened.pair(from: later, status: .refused), accepted)
            XCTAssertEqual(reopened.pair(from: "不是口令", status: .refused), accepted)
            XCTAssertEqual(PairingStore(defaults: defaults).load(), accepted)
        }
    }

    func testCanPasteAnyUnacceptedPairingRegardlessOfStatus() {
        let accepted = expected.afterConnected()
        for status in Status.allCases {
            XCTAssertTrue(canPastePairing(nil, status: status))
            XCTAssertTrue(canPastePairing(expected, status: status))
            XCTAssertFalse(canPastePairing(accepted, status: status))
        }
    }

    func testPendingPairingIsReplacedOnlyByDifferentValidCode() {
        let later = "#WC1." + String(repeating: "A", count: 59) + "#"
        let replacement = Pairing.parse(later)!
        XCTAssertEqual(pairingAfterPaste(nil, status: .unpaired, text: code), expected)
        XCTAssertEqual(pairingAfterPaste(expected, status: .refused, text: later), replacement)
        XCTAssertEqual(pairingAfterPaste(expected, status: .refused, text: "普通文字"), expected)
        XCTAssertNil(pairingAfterPaste(nil, status: .unpaired, text: "普通文字"))
        XCTAssertFalse(replacement.accepted)
        for status in Status.allCases {
            XCTAssertEqual(pairingAfterPaste(expected, status: status, text: later), replacement)
        }
        for status in Status.allCases {
            let accepted = expected.afterConnected()
            XCTAssertEqual(pairingAfterPaste(accepted, status: status, text: later), accepted)
        }
    }

    func testSameCodePreservesPendingAndPersistedRefusal() {
        for current in [expected, expected.afterRefused()] {
            for status in Status.allCases {
                XCTAssertEqual(pairingAfterPaste(current, status: status, text: code), current)
                withDefaults { defaults, _ in
                    let store = PairingStore(defaults: defaults)
                    store.save(current)
                    XCTAssertEqual(store.pair(from: code, status: status), current)
                    XCTAssertEqual(store.load(), current)
                }
            }
        }
    }

    func testPasteHintForMissingCodeRegardlessOfPendingStatus() {
        for status in Status.allCases {
            for current in [nil, expected, expected.afterRefused()] {
                XCTAssertEqual(pairingPasteHint(current, status: status, text: "普通微信消息"),
                               "没找到邀请。请复制孩子发来的整条邀请，再点「粘贴」。")
            }
        }
    }

    func testPasteHintForSameRefusedCodeIncludingPersistedRefusal() {
        XCTAssertEqual(pairingPasteHint(expected, status: .refused, text: code),
                       "这条邀请用过了，请孩子重新发一条")
        for status in Status.allCases {
            XCTAssertEqual(pairingPasteHint(expected.afterRefused(), status: status, text: code),
                           "这条邀请用过了，请孩子重新发一条")
        }
    }

    func testPasteHintForSameCodeStillConnecting() {
        for status in [Status.connecting, .offline] {
            XCTAssertEqual(pairingPasteHint(expected, status: status, text: code),
                           "这条邀请收到了，正在连接，请稍等")
        }
    }

    func testPasteHintClearsForDifferentValidCodeAndAcceptedPairing() {
        let later = "#WC1." + String(repeating: "A", count: 59) + "#"
        for status in Status.allCases {
            for current in [nil, expected, expected.afterRefused()] {
                XCTAssertNil(pairingPasteHint(current, status: status, text: later))
            }
            for text in ["普通微信消息", code, later] {
                XCTAssertNil(pairingPasteHint(expected.afterConnected(), status: status, text: text))
            }
        }
    }

    func testPendingSavedPairingCanBeReplacedInEveryStatus() {
        let later = "#WC1." + String(repeating: "A", count: 59) + "#"
        for status in Status.allCases {
            withDefaults { defaults, suite in
                let store = PairingStore(defaults: defaults)
                store.save(expected)
                let reopened = PairingStore(defaults: UserDefaults(suiteName: suite)!)
                XCTAssertEqual(reopened.pair(from: later, status: status), Pairing.parse(later))
                XCTAssertEqual(store.load(), Pairing.parse(later))
            }
        }
    }

    func testOnlyConnectedMakesPairingPermanent() {
        XCTAssertFalse(expected.accepted)
        let accepted = expected.afterConnected()
        XCTAssertTrue(accepted.accepted)
        XCTAssertEqual(accepted.agent, expected.agent)
        XCTAssertEqual(accepted.invite, expected.invite)
        XCTAssertEqual(accepted.afterConnected(), accepted)
    }

    func testUnacceptedSavedPairingCanBeReplacedAfterRefusal() {
        withDefaults { defaults, suite in
            let store = PairingStore(defaults: defaults)
            XCTAssertEqual(store.pair(from: code), expected)
            let reopened = PairingStore(defaults: UserDefaults(suiteName: suite)!)
            XCTAssertFalse(reopened.load()!.accepted)
            XCTAssertNil(reopened.pair(from: "不是口令", status: .refused))
            XCTAssertEqual(reopened.load(), expected)
            let later = "#WC1." + String(repeating: "A", count: 59) + "#"
            XCTAssertEqual(reopened.pair(from: later, status: .refused), Pairing.parse(later))
            XCTAssertEqual(store.load(), Pairing.parse(later))
        }
    }

    func testLegacyPairingWithoutAcceptedFlagIsNotPermanent() throws {
        let data = Data(#"{"agent":"0xold","invite":"old-ticket"}"#.utf8)
        let pairing = try JSONDecoder().decode(Pairing.self, from: data)
        XCTAssertFalse(pairing.accepted)
        XCTAssertFalse(pairing.refused)
        XCTAssertTrue(canPastePairing(pairing, status: .refused))
    }

    func testRefusalPersistsAcrossLaunchesUntilNewCodeReplacesIt() {
        withDefaults { defaults, suite in
            let store = PairingStore(defaults: defaults)
            store.save(expected.afterRefused())
            let reopened = PairingStore(defaults: UserDefaults(suiteName: suite)!)
            let refused = reopened.load()!
            XCTAssertTrue(refused.refused)
            XCTAssertFalse(refused.accepted)
            XCTAssertTrue(canPastePairing(refused, status: .refused))
            XCTAssertNil(reopened.pair(from: "不是口令", status: .refused))
            XCTAssertEqual(reopened.load(), refused)
            let later = "#WC1." + String(repeating: "A", count: 59) + "#"
            XCTAssertEqual(reopened.pair(from: later, status: .refused), Pairing.parse(later))
            XCTAssertFalse(store.load()!.refused)
            XCTAssertFalse(store.load()!.accepted)
        }
    }

    func testRefusalDoesNotChangeAcceptedPairing() {
        withDefaults { defaults, _ in
            let store = PairingStore(defaults: defaults)
            let accepted = expected.afterConnected()
            store.save(accepted.afterRefused())
            XCTAssertEqual(store.load(), accepted)
            XCTAssertFalse(store.load()!.refused)
        }
    }

    func testInvalidPasteDoesNotSavePairing() {
        withDefaults { defaults, _ in
            let store = PairingStore(defaults: defaults)
            XCTAssertNil(store.pair(from: "不是口令"))
            XCTAssertNil(store.load())
            XCTAssertEqual(store.pair(from: code), expected)
        }
    }

    func testDamagedLocalPairingAllowsFreshInvite() {
        withDefaults { defaults, _ in
            defaults.set(Data("{".utf8), forKey: "pairing")
            let store = PairingStore(defaults: defaults)
            XCTAssertNil(store.load())
            XCTAssertEqual(store.pair(from: code), expected)
            XCTAssertEqual(store.load(), expected)
        }
    }

    func testParsedTokenIsSubmittedAsInviteCode() throws {
        let pairing = try XCTUnwrap(Pairing.parse(code))
        var link = AgentProtocol(pairing: pairing, wire: Wire(me: Identity(), agent: pairing.agent))
        let outgoing = try XCTUnwrap(link.receive(#"{"type":"ONBOARD_REQUIRED"}"#).outgoing)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(outgoing.utf8)) as? Frame)
        XCTAssertEqual(frame["type"] as? String, "ONBOARD_SUBMIT")
        XCTAssertEqual((frame["payload"] as? Frame)?["invite_code"] as? String, expected.invite)
        XCTAssertEqual((frame["payload"] as? Frame)?["to"] as? String, expected.agent)
    }

    private func withDefaults(_ body: (UserDefaults, String) -> Void) {
        let suite = "PairingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        body(defaults, suite)
    }
}

extension PairingTests {
    func testStorefrontInvitationAndParentProof() throws {
        let china = ReplyPolicy(countryCode: "CHN")
        XCTAssertEqual(china.requirement(consented: true), .confirmDirect)
        XCTAssertEqual(china.requirement(consented: false), .confirmDirect)
        let invitation = try JSONSerialization.jsonObject(with: china.invitationBody(label: "Mom")) as? [String: Any]
        XCTAssertEqual(invitation?["no_ai"] as? Bool, true)
        XCTAssertEqual(invitation?["label"] as? String, "Mom")
        let other = try ReplyPolicy(countryCode: "HKG").invitationBody(label: "Dad")
        XCTAssertEqual(try JSONDecoder().decode([String: String].self, from: other), ["label": "Dad"])
        XCTAssertThrowsError(try ReplyPolicy(countryCode: nil).invitationBody(label: "Mom"))
        XCTAssertEqual(ReplyPolicy(countryCode: nil).requirement(consented: true), .wait)

        let pairing = try XCTUnwrap(Pairing.parse("家庭消息：https://family.example\n" + code))
        let identity = Identity()
        XCTAssertThrowsError(try pairing.directRequest(identity: identity))
        XCTAssertThrowsError(try expected.afterConnected().directRequest(identity: identity))
        let request = try pairing.afterConnected().directRequest(identity: identity, now: Date(timeIntervalSince1970: 123))
        XCTAssertEqual(request.url?.absoluteString, "https://family.example/family/no-ai")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.httpBody?.isEmpty == true)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Whatcha-Parent"), identity.address)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Whatcha-Time"), "123")
        let proof = "whatcha-no-ai-v1\n\(expected.agent)\n\(identity.address)\n123"
        // CryptoKit can produce different valid signatures for the same proof.
        let hex = try XCTUnwrap(request.value(forHTTPHeaderField: "X-Whatcha-Signature"))
        XCTAssertEqual(hex.count, 128)
        let signature = try Data(stride(from: 0, to: hex.count, by: 2).map { offset in
            try XCTUnwrap(UInt8(hex.dropFirst(offset).prefix(2), radix: 16))
        })
        let publicKey = try Curve25519.Signing.PrivateKey(rawRepresentation: identity.seed).publicKey
        XCTAssertTrue(publicKey.isValidSignature(signature, for: Data(proof.utf8)))
        XCTAssertFalse(publicKey.isValidSignature(signature, for: Data((proof + "\n").utf8)))
        let yes = Data(#"{"no_ai":true}"#.utf8)
        XCTAssertTrue(Pairing.confirmedDirect(status: 200, data: yes))
        for status in [nil, 201, 302, 401, 403, 404, 500] {
            XCTAssertFalse(Pairing.confirmedDirect(status: status, data: yes))
        }
        for body in ["", "{}", "null", #"{"no_ai":false}"#, #"{"no_ai":1}"#, #"{"no_ai":"true"}"#] {
            XCTAssertFalse(Pairing.confirmedDirect(status: 200, data: Data(body.utf8)))
        }
    }

    func testConsentPersistsOnlyForApprovedFamily() throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let consent = AIConsent(agent: "one", defaults: defaults)
        let policy = ReplyPolicy(countryCode: "USA")
        XCTAssertEqual(policy.requirement(consented: consent.accepted), .consent)
        consent.accept()
        XCTAssertEqual(policy.requirement(consented: AIConsent(agent: "one", defaults: defaults).accepted), .send)
        XCTAssertFalse(AIConsent(agent: "two", defaults: defaults).accepted)
    }

    func testDirectModeHidesHistoricalAndLateAIRepliesButKeepsManualMessages() {
        let question = Line(fromParent: true, text: "Hi", at: 1, delivery: .sent)
        let generated = Line(fromParent: false, text: "AI", at: 2)
        var manual = Line(fromParent: false, text: "Family", at: 3)
        manual.childSequence = 42
        let history = [question, generated, manual]
        let failed = [question].failOldest("402")
        XCTAssertEqual(ReplyPolicy.ai.visible(failed).first?.failure, .insufficientCredits)
        XCTAssertNil(ReplyPolicy.direct.visible(failed).first?.failure)
        XCTAssertEqual(ReplyPolicy.direct.visible(failed).first?.delivery, .done)
        XCTAssertEqual(ReplyPolicy.direct.visible(history), [question, manual])
        XCTAssertEqual(ReplyPolicy.checking.visible(history), [question, manual])
        XCTAssertEqual(ReplyPolicy.ai.visible(history), history)
        for result in ["", "late model output"] {
            XCTAssertEqual(ReplyPolicy.direct.receiving(result, in: [question], at: 4), [question].answerOldest())
        }
        XCTAssertEqual(ReplyPolicy.ai.receiving("yes", in: [question], at: 4).last?.text, "yes")
        XCTAssertEqual(ReplyPolicy.ai.receiving("", in: [question], at: 4).count, 1)
    }
}
