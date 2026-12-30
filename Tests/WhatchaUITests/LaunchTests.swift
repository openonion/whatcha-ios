import XCTest
import UIKit

final class LaunchTests: XCTestCase {
    func testChildCanStartDemoWithoutPastingOrInstalling() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-AppleLanguages", "(en)"]
        app.launchEnvironment["WHATCHA_TEST_CHILD_CONNECTION"] = UUID().uuidString
        app.launch()
        let child = app.buttons["I’m a child"]
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        child.tap()
        let demo = app.buttons["open-demo-family"]
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        XCTAssertTrue(demo.isHittable)
        demo.tap()
        XCTAssertTrue(app.buttons["demo-invite"].waitForExistence(timeout: 5))
        XCTAssertTrue(demo.waitForNonExistence(timeout: 5))
        let chooseRole = app.buttons["Choose role"]
        let paste = app.buttons["family-setup-paste"]
        XCTAssertFalse(chooseRole.exists)
        XCTAssertFalse(paste.exists)
        app.buttons["demo-close"].tap()
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        XCTAssertTrue(chooseRole.waitForExistence(timeout: 5))
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
    }

    func testDemoFamilyNeedsNoConnectionAndResetsOnClose() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-AppleLanguages", "(en)"]
        app.launch()
        let demo = app.buttons["open-demo-family"]
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        if !demo.isHittable { app.swipeUp() }
        demo.tap()
        let invite = app.buttons["demo-invite"]
        XCTAssertTrue(invite.waitForExistence(timeout: 5))
        let parent = app.buttons["I’m a parent"]
        XCTAssertTrue(parent.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["I’m a child"].exists)
        invite.tap()
        app.buttons["demo-accept"].tap()
        let input = app.descendants(matching: .any).matching(identifier: "demo-message").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("See you soon")
        app.buttons["demo-send"].tap()
        XCTAssertTrue(app.staticTexts["See you soon"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let role = app.buttons["demo-role"]
        if !role.isHittable { app.swipeDown() }
        role.tap()
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "I’m a parent")).count, 1)
        parent.tap()
        input.tap()
        input.typeText("See you at six")
        app.buttons["demo-send"].tap()
        XCTAssertTrue(app.staticTexts["See you at six"].waitForExistence(timeout: 5))
        app.buttons["demo-close"].tap()
        XCTAssertTrue(demo.waitForExistence(timeout: 5))
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        demo.tap()
        XCTAssertTrue(invite.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["See you soon"].exists)
    }

    func testRolePickerPrivacyStaysInApp() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-AppleLanguages", "(en)"]
        app.launch()
        let policy = app.buttons["Privacy policy"]
        XCTAssertTrue(policy.waitForExistence(timeout: 5))
        if !policy.isHittable { app.swipeUp() }
        policy.tap()
        let content = app.staticTexts["family-policy-content"]
        XCTAssertTrue(content.waitForExistence(timeout: 5))
        XCTAssertTrue(content.label.contains("What stays on the phone"))
        app.buttons["Close"].tap()
        XCTAssertTrue(app.buttons["I’m a parent"].waitForExistence(timeout: 5))
    }

    func testEnglishRolePickerIncludesPrivacyPolicy() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.buttons["I’m a parent"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["I’m a child"].exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "Privacy policy").firstMatch.exists)
    }

    func testPhysicalPushRegistration() throws {
        guard ProcessInfo.processInfo.environment["WHATCHA_PHYSICAL_PUSH"] == "1" else {
            throw XCTSkip("Opt-in Apple sandbox push registration on a test phone.")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-uitest-role-picker", "-uitest-apns-registration"]
        app.launch()
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if alert.waitForExistence(timeout: 5) {
            let allow = alert.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许"])).firstMatch
            if allow.exists { allow.tap() }
        }
        XCTAssertTrue(app.buttons["I’m a parent"].waitForExistence(timeout: 10))
        let registration = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in alert.exists }, object: nil)
        _ = XCTWaiter.wait(for: [registration], timeout: 7)
    }

    func testChildManagementAgainstFamilyService() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let origin = environment["WHATCHA_TEST_FAMILY_ORIGIN"],
              let token = environment["WHATCHA_TEST_FAMILY_TOKEN"] else {
            throw XCTSkip("Opt-in synthetic family HTTPS fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-uitest-role-picker"]
        app.launchEnvironment["WHATCHA_TEST_CHILD_CONNECTION"] = "test-\(UUID().uuidString)"
        app.launch()
        app.buttons["I’m a child"].tap()
        let setup = app.buttons["family-setup-paste"]
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
        UIPasteboard.general.string = "在干嘛 · 管理邀请\n家庭服务：\(origin)\n管理口令：\(token)"
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in setup.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed)
        for _ in 0..<4 where !setup.isHittable { app.swipeUp() }
        setup.tap()
        let parent = app.descendants(matching: .any).matching(identifier: "family-conversation-review-session").firstMatch
        XCTAssertTrue(parent.waitForExistence(timeout: 12))
        XCTAssertFalse(UIPasteboard.general.hasStrings)
        XCTAssertTrue(app.descendants(matching: .any)["family-message-count"].exists)
        keepScreenshot(app, named: "child-family-list")
        parent.tap()
        XCTAssertTrue(app.staticTexts["Review question"].waitForExistence(timeout: 6))
        let draft = app.descendants(matching: .any).matching(identifier: "child-draft").firstMatch
        XCTAssertTrue(draft.exists)
        draft.tap()
        let reply = "Reply \(UUID().uuidString.prefix(8))"
        draft.typeText(reply)
        app.buttons["send-message"].tap()
        XCTAssertTrue(app.staticTexts[reply].waitForExistence(timeout: 10))
        keepScreenshot(app, named: "child-direct-reply")
        app.navigationBars.buttons.firstMatch.tap()
        let signOut = app.buttons["disconnect-admin"]
        for _ in 0..<5 where !signOut.isHittable { app.swipeUp() }
        signOut.tap()
        let confirm = app.buttons["Disconnect this phone only"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertFalse(setup.exists)
        confirm.tap()
        XCTAssertTrue(setup.waitForExistence(timeout: 5))
    }

    func testParentAndChildShareOneConversation() throws {
        let env = ProcessInfo.processInfo.environment
        let generate = env["WHATCHA_TEST_GENERATE_INVITE"] == "1"
        guard generate || env["WHATCHA_TEST_PARENT_INVITE"] != nil,
              let origin = env["WHATCHA_TEST_FAMILY_ORIGIN"],
              let token = env["WHATCHA_TEST_FAMILY_TOKEN"] else {
            throw XCTSkip("Opt-in synthetic relay and HTTPS family fixture.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let testID = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-uitest-role-picker"]
        app.launchEnvironment["WHATCHA_TEST_CHAT_STORE"] = testID
        app.launchEnvironment["WHATCHA_TEST_CHILD_CONNECTION"] = "test-\(testID)"
        app.launch()
        let invitation = generate ? nil : env["WHATCHA_TEST_PARENT_INVITE"]
        if generate {
            app.buttons["I’m a child"].tap()
            paste("家庭服务：\(origin)\n管理口令：\(token)", into: app.buttons["family-setup-paste"])
            let add = app.buttons["open-family-invite"]
            if add.waitForExistence(timeout: 3) { add.tap() }
            let label = app.textFields["family-invite-label"]
            XCTAssertTrue(label.waitForExistence(timeout: 10))
            label.tap()
            label.typeText("Sprint Parent")
            let generate = app.buttons["Create invitation"]
            XCTAssertTrue(generate.waitForExistence(timeout: 5))
            XCTAssertTrue(generate.isHittable)
            if app.keyboards.firstMatch.exists {
                XCTAssertLessThanOrEqual(generate.frame.maxY, app.keyboards.firstMatch.frame.minY + 0.5)
            }
            generate.tap()
            let copy = app.buttons["copy-family-invite"]
            XCTAssertTrue(copy.waitForExistence(timeout: 10))
            copy.tap()
            keepScreenshot(app, named: "child-invite")
            if !app.buttons["Choose role"].isHittable { app.swipeUp() }
            app.buttons["Choose role"].tap()
        }
        app.buttons["I’m a parent"].tap()
        paste(invitation, into: app.buttons["pairing-paste"])

        let composer = app.descendants(matching: .any).matching(identifier: "parent-draft").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 35))
        composer.tap()
        composer.typeText("What were you working on this morning?")
        app.buttons["send-message"].tap()
        let consent = app.alerts.buttons["Allow and send"]
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let ai = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label CONTAINS %@", "ai-reply", "库存"
        )).firstMatch
        XCTAssertTrue(ai.waitForExistence(timeout: 90))
        assertVisibleReply(ai, above: composer)
        keepScreenshot(app, named: "parent-keyboard")

        app.buttons["About"].tap()
        app.buttons["Choose role"].tap()
        app.buttons["I’m a child"].tap()
        if !generate {
            paste("家庭服务：\(origin)\n管理口令：\(token)", into: app.buttons["family-setup-paste"])
        }
        let family = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "family-conversation-", "Sprint Parent"
        )).firstMatch
        XCTAssertTrue(family.waitForExistence(timeout: 15))
        keepScreenshot(app, named: "family-inbox")
        family.tap()
        XCTAssertTrue(app.staticTexts["What were you working on this morning?"].waitForExistence(timeout: 7))
        let childDraft = app.descendants(matching: .any).matching(identifier: "child-draft").firstMatch
        XCTAssertTrue(childDraft.waitForExistence(timeout: 7))
        if env["WHATCHA_TEST_MICROPHONE"] == "1" { checkLiveMicrophone(app) }
        childDraft.tap()
        let reply = "Reply \(testID.prefix(8))"
        childDraft.typeText(reply)
        app.buttons["send-message"].tap()
        XCTAssertTrue(app.staticTexts[reply].waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
        assertVisibleReply(app.staticTexts[reply], above: childDraft)
        keepScreenshot(app, named: "child-sprint-reply")
        app.navigationBars.buttons.firstMatch.tap()
        let preview = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "family-conversation-", reply
        )).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        if !app.buttons["Choose role"].isHittable { app.swipeUp() }
        app.buttons["Choose role"].tap()
        app.buttons["I’m a parent"].tap()
        let direct = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@ AND label ENDSWITH %@", "child-reply", reply)
        ).firstMatch
        XCTAssertTrue(direct.waitForExistence(timeout: 15))
        XCTAssertTrue(ai.exists)
        assertVisibleReply(direct, above: composer)
        assertVisibleReply(ai, above: composer)
        keepScreenshot(app, named: "parent-both-sources")

        app.buttons["About"].tap()
        app.buttons["Pair again"].tap()
        let hold = app.descendants(matching: .any)["hold-confirm"]
        XCTAssertTrue(hold.waitForExistence(timeout: 5))
        hold.press(forDuration: 1.3)
        paste(invitation, into: app.buttons["pairing-paste"])
        XCTAssertTrue(app.staticTexts["This invitation expired or was already used.\nAsk your child for a new one."].waitForExistence(timeout: 20))
        app.buttons["previous-chat"].tap()
        XCTAssertTrue(direct.waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        app.buttons["I’m a parent"].tap()
        XCTAssertTrue(direct.waitForExistence(timeout: 15))
        XCTAssertTrue(ai.exists)
        assertVisibleReply(direct, above: composer)
        assertVisibleReply(ai, above: composer)
        keepScreenshot(app, named: "parent-reopen")
    }

    private func assertVisibleReply(_ reply: XCUIElement, above composer: XCUIElement) {
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            reply.isHittable && reply.frame.maxY <= composer.frame.minY
        }, object: reply)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 5), .completed)
    }

    private func paste(_ invitation: String?, into button: XCUIElement) {
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        if let invitation { UIPasteboard.general.string = invitation }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in button.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 7), .completed)
        for _ in 0..<4 where !button.isHittable { XCUIApplication().swipeUp() }
        button.tap()
        if button.identifier == "pairing-paste" {
            let connect = XCUIApplication().buttons["connect-invitation"]
            if connect.waitForExistence(timeout: 3) { connect.tap() }
        }
    }

    func testFirstLaunchMakesParentEntryProminentAndChildEntryReachable() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-uitest-role-picker",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        let parent = app.buttons["I’m a parent"]
        let child = app.buttons["I’m a child"]
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        XCTAssertTrue(parent.isHittable)
        XCTAssertTrue(child.isHittable)
        XCTAssertEqual(parent.frame.midX, child.frame.midX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(parent.frame.width - child.frame.width, 30)
        XCTAssertGreaterThanOrEqual(child.frame.height, 44)
        keepScreenshot(app, named: "family-role-picker")
        child.tap()
        XCTAssertTrue(app.navigationBars["Family"].waitForExistence(timeout: 5))
        let copy = app.buttons["copy-install-prompt"]
        XCTAssertTrue(copy.isHittable)
        keepScreenshot(app, named: "install-start")
        copy.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Copied. Paste on your computer.")).firstMatch.exists)
        keepScreenshot(app, named: "install-guide")
        XCTAssertTrue(app.buttons["family-setup-paste"].exists)
        if !app.buttons["Choose role"].isHittable { app.swipeUp() }
        app.buttons["Choose role"].tap()
        parent.tap()
        XCTAssertTrue(app.buttons["pairing-paste"].waitForExistence(timeout: 5))
    }

    func testPhysicalDeviceSoftwareStatus() throws {
        guard ProcessInfo.processInfo.environment["WHATCHA_PHYSICAL_REVIEW"] == "1" else {
            throw XCTSkip("Opt-in read-only device check.")
        }
        continueAfterFailure = false
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let general = settings.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "General")).firstMatch
        for _ in 0..<4 {
            if general.exists { break }
            let back = settings.navigationBars.buttons.firstMatch
            if back.exists { back.tap() }
        }
        for _ in 0..<4 {
            if general.isHittable { break }
            settings.swipeUp()
        }
        XCTAssertTrue(general.waitForExistence(timeout: 5))
        general.tap()
        let update = settings.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Software Update")).firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 5))
        update.tap()
        // Let the device finish its own update check; do not install or accept
        // any update, terms or credential prompt from this read-only test.
        let checking = settings.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Checking for Update")).firstMatch
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !checking.exists }, object: nil)
        _ = XCTWaiter.wait(for: [finished], timeout: 30)
        let retryUpdate = settings.buttons["Try Again"]
        if retryUpdate.exists {
            retryUpdate.tap()
            let checked = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !checking.exists }, object: nil)
            _ = XCTWaiter.wait(for: [checked], timeout: 30)
        }
        keepScreenshot(settings, named: "physical-software-update-status")
        print(settings.debugDescription)
    }

    func testPhysicalReviewFlow() throws {
        guard ProcessInfo.processInfo.environment["WHATCHA_PHYSICAL_REVIEW"] == "1" else {
            throw XCTSkip("Opt-in live review test; use only the isolated fictional-data service.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)"]
        // No DEBUG launch seams: exercise the installed Release build and its
        // normal pairing and persistence. The host supplies the review clipboard.
        app.launch()
        let parent = app.buttons["I’m a parent"]
        if parent.exists { parent.tap() }
        let paste = app.buttons["pairing-paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        keepScreenshot(app, named: "physical-unpaired")
        paste.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allowPaste = springboard.buttons["Allow Paste"]
        if allowPaste.waitForExistence(timeout: 3) { allowPaste.tap() }
        let connect = app.buttons["connect-invitation"]
        if connect.waitForExistence(timeout: 3) { connect.tap() }
        let composer = app.descendants(matching: .any).matching(identifier: "parent-draft").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 30))
        composer.tap()
        composer.typeText("在干嘛")
        app.buttons["send-message"].tap()
        let consent = app.alerts.buttons["Allow and send"]
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let firstAnswer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "今天我在图书馆整理读书笔记")).firstMatch
        XCTAssertTrue(firstAnswer.waitForExistence(timeout: 30))
        keepScreenshot(app, named: "physical-first-reply")
        composer.tap()
        composer.typeText("最近怎么样？")
        app.buttons["send-message"].tap()
        let secondAnswer = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "这是小乐的演示回复")).firstMatch
        XCTAssertTrue(secondAnswer.waitForExistence(timeout: 30))
        keepScreenshot(app, named: "physical-second-reply")
        app.terminate()
        app.launch()
        XCTAssertTrue(secondAnswer.waitForExistence(timeout: 15))
        XCTAssertTrue(firstAnswer.exists)
        app.buttons["About"].tap()
        XCTAssertTrue(app.buttons["Privacy policy"].waitForExistence(timeout: 5))
        keepScreenshot(app, named: "physical-reopened-privacy")
    }

    private func keepScreenshot(_ app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testUnpairedPasteDoesNotAskPermission() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-unpaired", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        defer { app.terminate() }
        let paste = app.buttons["pairing-paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        // The system owns the accessibility label; VoiceOver reads "Paste".
        print("pairing-paste measured frame: \(paste.frame)")
        XCTAssertEqual(paste.frame.width, 240, accuracy: 1)
        XCTAssertGreaterThanOrEqual(paste.frame.height, 60)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "unpaired"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        let points = [(0.5, 0.5), (0.05, 0.5), (0.95, 0.5), (0.5, 0.1),
                      (0.5, 0.9), (0.15, 0.25), (0.85, 0.75)]
        for (index, point) in points.enumerated() {
            if index > 0 {
                app.terminate()
                app.launch()
            }
            XCTAssertFalse(app.staticTexts["No invitation found. Copy the entire invitation from your child and tap Paste."].exists)
            pasteFreshText(in: app, at: CGVector(dx: point.0, dy: point.1))
        }
        let invalidPaste = XCTAttachment(screenshot: app.screenshot())
        invalidPaste.name = "invalid-paste"
        invalidPaste.lifetime = .keepAlways
        add(invalidPaste)
    }

    private func pasteFreshText(in app: XCUIApplication, at point: CGVector) {
        let paste = app.buttons["pairing-paste"]
        UIPasteboard.general.string = "普通微信消息 \(UUID().uuidString)"
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in paste.isHittable && paste.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed)
        print("pairing-paste tap \(point), measured frame: \(paste.frame)")
        paste.coordinate(withNormalizedOffset: point).tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permission = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in springboard.alerts.count + app.alerts.count > 0 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [permission], timeout: 3), .timedOut)
        XCTAssertTrue(app.staticTexts["No invitation found. Copy the entire invitation from your child and tap Paste."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "parent-draft").firstMatch.exists)
        print("pairing-paste alerts: \(springboard.alerts.count + app.alerts.count)")
    }

    func testCopiedInstallPromptHasNoManagementSecret() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-uitest-role-picker"]
        app.launch()
        app.buttons["I’m a child"].tap()
        let copy = app.buttons["copy-install-prompt"]
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        copy.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Copied. Paste on your computer.")).firstMatch.waitForExistence(timeout: 3))
        keepScreenshot(app, named: "install-prompt-copied")
    }

    func testParentRecordingKeepsTheChatResponsive() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["WHATCHA_TEST_PARENT_INVITE"] != nil || env["WHATCHA_TEST_GENERATE_INVITE"] == "1",
              let origin = env["WHATCHA_TEST_FAMILY_ORIGIN"],
              let token = env["WHATCHA_TEST_FAMILY_TOKEN"] else {
            throw XCTSkip("Opt-in synthetic family fixture for recording.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        let testID = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(en)", "-uitest-role-picker"]
        app.launchEnvironment["WHATCHA_TEST_CHAT_STORE"] = testID
        app.launchEnvironment["WHATCHA_TEST_CHILD_CONNECTION"] = "test-\(testID)"
        app.launch()
        if env["WHATCHA_TEST_GENERATE_INVITE"] == "1" {
            app.buttons["I’m a child"].tap()
            paste("家庭服务：\(origin)\n管理口令：\(token)", into: app.buttons["family-setup-paste"])
            let add = app.buttons["open-family-invite"]
            if add.waitForExistence(timeout: 3) { add.tap() }
            let label = app.textFields["family-invite-label"]
            XCTAssertTrue(label.waitForExistence(timeout: 10))
            label.tap()
            label.typeText("Record Parent")
            let generate = app.buttons["Create invitation"]
            XCTAssertTrue(generate.waitForExistence(timeout: 5))
            XCTAssertTrue(generate.isHittable)
            if app.keyboards.firstMatch.exists {
                XCTAssertLessThanOrEqual(generate.frame.maxY, app.keyboards.firstMatch.frame.minY + 0.5)
            }
            generate.tap()
            let copy = app.buttons["copy-family-invite"]
            XCTAssertTrue(copy.waitForExistence(timeout: 10))
            copy.tap()
            if !app.buttons["Choose role"].isHittable { app.swipeUp() }
            app.buttons["Choose role"].tap()
        }
        app.buttons["I’m a parent"].tap()
        paste(env["WHATCHA_TEST_PARENT_INVITE"], into: app.buttons["pairing-paste"])
        let record = app.buttons["record-message"]
        XCTAssertTrue(record.waitForExistence(timeout: 35))
        record.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许", "OK"])).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.buttons["Cancel recording"].exists
                || app.staticTexts["No microphone available. Check the audio input."].exists
                || app.staticTexts["No audio from Simulator. Check microphone access and input on your Mac."].exists
                || app.staticTexts["Microphone not responding. Check the audio input and try again."].exists
                || app.staticTexts["To record a message, allow microphone access for Whatcha in Settings."].exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 11), .completed)
        XCTAssertTrue(app.buttons["About"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["About"].isHittable)
        app.buttons["About"].tap()
        XCTAssertTrue(app.buttons["Privacy policy"].waitForExistence(timeout: 5))
        keepScreenshot(app, named: "parent-recording-responsive")
        if app.buttons["Cancel recording"].exists { app.buttons["Cancel recording"].tap() }
    }

    func testUnpairedLaunchStaysInForeground() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-unpaired"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        let leftForeground = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in app.state != .runningForeground }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [leftForeground], timeout: 3), .timedOut)
        XCTAssertTrue(app.buttons["pairing-paste"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "parent-draft").firstMatch.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}

extension LaunchTests {
    private func launchChatFixture(_ arguments: [String]) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-uitest-large-chat", "-AppleLanguages", "(en)"] + arguments
        app.launchEnvironment["WHATCHA_TEST_CHAT_STORE"] = UUID().uuidString
        app.launch()
        return app
    }

    private func isolatedParent(_ arguments: [String] = []) -> XCUIApplication {
        let app = launchChatFixture(arguments)
        let parent = app.buttons["I’m a parent"]
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        if !parent.isHittable { app.swipeUp() }
        parent.tap()
        XCTAssertTrue(app.buttons["record-message"].waitForExistence(timeout: 5))
        return app
    }

    func testLegacyPhotoVoiceOverUsesEnglish() {
        let app = launchChatFixture(["-uitest-legacy-photo"])
        let message = app.descendants(matching: .any)["parent-message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        XCTAssertEqual(message.label, "Me: Photo")
    }

    #if targetEnvironment(simulator)
    func testStalledMicrophoneShowsInputAdviceAndAllowsRetry() {
        let app = isolatedParent(["-uitest-stalled-microphone"])
        let record = app.buttons["record-message"]
        record.tap()
        let advice = app.staticTexts["No audio from Simulator. Check microphone access and input on your Mac."]
        XCTAssertTrue(advice.waitForExistence(timeout: 4))
        XCTAssertTrue(record.isEnabled && record.isHittable)
        XCTAssertFalse(app.buttons["Send voice message"].exists)
        XCTAssertTrue(app.buttons["About"].isHittable)
    }
    #endif

    func testMissingMicrophoneLeavesChatUsable() {
        let app = isolatedParent(["-uitest-no-microphone"])
        app.buttons["record-message"].tap()
        XCTAssertTrue(app.staticTexts["No microphone available. Check the audio input."].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["record-message"].isEnabled)
        XCTAssertTrue(app.buttons["About"].isHittable)
    }

    func testLiveMicrophoneStartsWithoutPairingService() throws {
        guard ProcessInfo.processInfo.environment["WHATCHA_TEST_MICROPHONE"] == "1" else {
            throw XCTSkip("Set WHATCHA_TEST_MICROPHONE=1 with a working simulator or device input.")
        }
        checkLiveMicrophone(isolatedParent())
    }

    private func checkLiveMicrophone(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["record-message"].waitForExistence(timeout: 5))
        app.buttons["record-message"].tap()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let allow = system.buttons.matching(NSPredicate(format: "label IN %@", ["Allow", "允许", "OK"])).firstMatch
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        let cancel = app.buttons["Cancel recording"]
        guard cancel.waitForExistence(timeout: 11) else {
            keepScreenshot(app, named: "microphone-start-failed")
            let failures = ["No microphone available", "No audio from Simulator", "Microphone not responding",
                            "Recording didn’t start", "To record a message"]
            let reason = failures.first { message in
                app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", message)).firstMatch.exists
            }
            XCTFail("Recorder clock did not advance. \(reason ?? "See screenshot and audio logs.")")
            return
        }
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(app.buttons["record-message"].waitForExistence(timeout: 3))
    }

    func testPairAgainAtLargestDynamicType() {
        let app = isolatedParent(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        app.buttons["About"].tap()
        let change = app.buttons["Pair again"]
        XCTAssertTrue(change.waitForExistence(timeout: 4))
        change.tap()
        let confirm = app.descendants(matching: .any)["hold-confirm"]
        let cancel = app.buttons["hold-cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 4))
        XCTAssertTrue(confirm.isHittable && cancel.isHittable)
        XCTAssertTrue(app.frame.contains(confirm.frame) && app.frame.contains(cancel.frame))
        XCTAssertLessThanOrEqual(confirm.frame.maxY, cancel.frame.minY)
        keepScreenshot(app, named: "pair-again-largest-text")
        cancel.tap()
        XCTAssertTrue(app.buttons["record-message"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["pairing-paste"].exists)

        app.buttons["About"].tap()
        XCTAssertTrue(change.waitForExistence(timeout: 4))
        change.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.press(forDuration: 1.3)
        let back = app.buttons["previous-chat"]
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        XCTAssertTrue(back.isHittable && app.frame.contains(back.frame))
        XCTAssertTrue(app.buttons["pairing-paste"].isHittable)
        keepScreenshot(app, named: "previous-chat-largest-text")
    }

    func testParentSetupAtLargestDynamicType() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-AppleLanguages", "(en)",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["WHATCHA_TEST_CHAT_STORE"] = UUID().uuidString
        app.launch()
        let child = app.buttons["I’m a child"]
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        if !child.isHittable { app.swipeUp() }
        XCTAssertTrue(child.isHittable)
        let parent = app.buttons["I’m a parent"]
        XCTAssertEqual(child.frame.width, parent.frame.width, accuracy: 1)
        keepScreenshot(app, named: "roles-largest-text")
        if !parent.isHittable { app.swipeDown() }
        parent.tap()
        let paste = app.buttons["pairing-paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(paste.frame.maxY, app.frame.maxY - 8)
        XCTAssertTrue(app.frame.contains(paste.frame))
        XCTAssertGreaterThanOrEqual(paste.frame.height, 60)
        keepScreenshot(app, named: "paste-largest-text")
    }

    func testReconnectingAtLargestDynamicType() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-uitest-large-chat", "-uitest-reconnecting",
                               "-AppleLanguages", "(en)", "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["WHATCHA_TEST_CHAT_STORE"] = UUID().uuidString
        app.launch()
        let parent = app.buttons["I’m a parent"]
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        if !parent.isHittable { app.swipeUp() }
        parent.tap()
        let queued = app.staticTexts["parent-delivery"]
        XCTAssertTrue(queued.waitForExistence(timeout: 5))
        let title = app.staticTexts["chat-title"]
        let connecting = app.staticTexts["chat-connecting"]
        XCTAssertEqual(title.label, "Alex")
        XCTAssertEqual(connecting.label, "Connecting…")
        XCTAssertEqual(queued.label, "Queued")
        XCTAssertLessThanOrEqual(title.frame.maxY, connecting.frame.minY)
        XCTAssertLessThanOrEqual(connecting.frame.maxY, queued.frame.minY)
        XCTAssertLessThanOrEqual(queued.frame.maxY, app.buttons["record-message"].frame.minY)
        keepScreenshot(app, named: "connecting-largest-text")
    }

    func testParentChatAtLargestDynamicType() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-role-picker", "-uitest-large-chat", "-AppleLanguages", "(en)",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["WHATCHA_TEST_CHAT_STORE"] = UUID().uuidString
        app.launch()
        let parent = app.buttons["I’m a parent"]
        XCTAssertTrue(parent.waitForExistence(timeout: 5))
        if !parent.isHittable { app.swipeUp() }
        parent.tap()
        let field = app.descendants(matching: .any)["parent-draft"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pairing-paste"].exists)
        XCTAssertEqual(app.staticTexts["chat-title"].label, "Alex")
        keepScreenshot(app, named: "parent-empty-draft-largest-text")
        let reply = app.descendants(matching: .any)["ai-reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5))
        let record = app.buttons["record-message"]
        XCTAssertTrue(record.isHittable)
        XCTAssertLessThanOrEqual(reply.frame.maxY, record.frame.minY)
        XCTAssertLessThanOrEqual(record.frame.maxY, field.frame.minY)
        field.tap()
        field.typeText("Thanks")
        let send = app.buttons["send-message"]
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        XCTAssertTrue(send.isHittable)
        XCTAssertLessThanOrEqual(field.frame.maxX, send.frame.minX)
        keepScreenshot(app, named: "parent-largest-text")
    }
}
