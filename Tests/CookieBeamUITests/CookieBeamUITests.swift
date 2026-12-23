import XCTest
import CookieBeam
@testable import CookieBeamUI

/// Tests for the SwiftUI module's pure logic (the Android UI module does not exist yet, so these
/// have no Android counterpart).
final class CookieBeamUITests: XCTestCase {
    // ios-only: limited HTML keeps links, bold, italics and line breaks
    func testLimitedHtmlKeepsLinksBoldItalicsAndLineBreaks() {
        let runs = LimitedHTML.runs(#"We use <b>cookies</b>.<br>See <a href="https://example.com/privacy">Privacy &amp; policy</a> <i>now</i>"#)
        XCTAssertEqual(runs, [
            LimitedHTML.Run(text: "We use "),
            LimitedHTML.Run(text: "cookies", bold: true),
            LimitedHTML.Run(text: ".\nSee "),
            LimitedHTML.Run(text: "Privacy & policy", link: URL(string: "https://example.com/privacy")),
            LimitedHTML.Run(text: " "),
            LimitedHTML.Run(text: "now", italic: true),
        ])
    }

    // ios-only: limited HTML drops unknown tags and unsafe link schemes
    func testLimitedHtmlDropsUnknownTagsAndUnsafeLinkSchemes() {
        XCTAssertEqual(LimitedHTML.plainText("<span>Hi</span> <script>x</script>"), "Hi x")
        let runs = LimitedHTML.runs(#"<a href="javascript:alert(1)">bad</a>"#)
        XCTAssertEqual(runs, [LimitedHTML.Run(text: "bad")])
        XCTAssertEqual(LimitedHTML.plainText("a < b"), "a < b")
    }

    // ios-only: the sheet starts from the stored decision, else the category defaults
    func testInitialChoicesUseTheStoredDecisionElseTheCategoryDefaults() throws {
        let config = try MobileConfig.parse(Self.fixture("mobile-config-v1-de.json"))
        XCTAssertEqual(
            ConsentSheetModel.initialChoices(config, stored: nil),
            ["necessary": true, "analytics": false, "marketing": false, "preferences": false]
        )
        let stored = ConsentState(
            consentId: "id",
            choices: ["necessary": false, "analytics": true, "marketing": false, "preferences": false],
            decidedAtEpochMs: 0,
            consentRevision: 3,
            configHash: "h",
            regionalRuleId: "eu-gdpr",
            language: "de",
            method: .custom
        )
        XCTAssertEqual(
            ConsentSheetModel.initialChoices(config, stored: stored),
            ["necessary": true, "analytics": true, "marketing": false, "preferences": false]
        )
        let autoGrant = ConsentState(
            consentId: "id", choices: ["analytics": true], decidedAtEpochMs: 0, consentRevision: 3,
            configHash: "h", language: "de", method: .autoGrant
        )
        XCTAssertEqual(ConsentSheetModel.initialChoices(config, stored: autoGrant)["analytics"], false, "an auto-grant is not a user choice")
    }

    struct MissingFixture: Error, CustomStringConvertible {
        let description: String
    }

    /// Same lookup as the core tests' `Fixtures` (`sdks/contract/fixtures` holds the one copy).
    static func fixture(_ name: String) throws -> String {
        let sdks = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidates = [
            sdks.appendingPathComponent("contract/fixtures").appendingPathComponent(name),
        ]
        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        }
        throw MissingFixture(description: "fixture \(name) not found in \(candidates.map(\.path))")
    }
}
