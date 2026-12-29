import XCTest

final class InstallPromptTests: XCTestCase {
    func testInstallPromptHasNoFamilySecretOrLiveInvite() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "INSTALL", withExtension: "md"))
        let text = try String(contentsOf: url, encoding: .utf8)
        let start = try XCTUnwrap(text.range(of: "```text\n"))
        let end = try XCTUnwrap(text.range(of: "\n```", range: start.upperBound..<text.endIndex))
        let prompt = String(text[start.upperBound..<end.lowerBound])
        XCTAssertTrue(prompt.contains("请在这台电脑上帮我安装并验证「在干嘛」的家庭服务"))
        XCTAssertTrue(prompt.contains("家庭服务："))
        XCTAssertTrue(prompt.contains("管理口令："))
        XCTAssertFalse(prompt.contains("家庭服务：https://"))
        XCTAssertNil(prompt.range(of: #"管理口令：[0-9a-fA-F]{32,}"#, options: .regularExpression))
        XCTAssertFalse(prompt.contains("#WC1."))
    }
}
