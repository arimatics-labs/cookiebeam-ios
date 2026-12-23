import XCTest
@testable import CookieBeam

/// Mirrors `ConsentUiTest.kt` (Android). Each test names its Android counterpart.
final class ConsentUiTests: XCTestCase {
    private func read(_ file: String) throws -> MobileConfig {
        try MobileConfig.parse(Fixtures.read(file))
    }

    // android: banner model uses the resolved language with regional overrides applied server side
    func testBannerModelUsesTheResolvedLanguageWithRegionalOverridesAppliedServerSide() throws {
        let banner = ConsentUi.banner(try read("mobile-config-v1-de.json"))
        XCTAssertEqual(banner.title, "Ihre Privatsphäre (DSGVO)")
        XCTAssertEqual(banner.acceptAllLabel, "Alle akzeptieren")
        XCTAssertEqual(banner.rejectAllLabel, "Alle ablehnen", "reject is always offered on the first layer")
        XCTAssertEqual(banner.language, "de")
        XCTAssertEqual(banner.privacyPolicyUrl, "https://example.com/privacy")
        XCTAssertFalse(banner.showDoNotSellLink)

        XCTAssertTrue(ConsentUi.banner(try read("mobile-config-v1-us-ca.json")).showDoNotSellLink)
        XCTAssertEqual(ConsentUi.banner(try read("mobile-config-v1-fr-platform.json")).title, "Nous utilisons des cookies")
    }

    // android: banner description keeps safe links only
    func testBannerDescriptionKeepsSafeLinksOnly() throws {
        let banner = ConsentUi.banner(try read("mobile-config-v1-us-ca.json"))
        let links = banner.description.spans.filter { $0.url != nil }
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links.first?.url, "https://example.com/privacy")
        XCTAssertEqual(links.first?.text, "Privacy policy")
        XCTAssertEqual(banner.description.plainText, "We use cookies to run this app. Privacy policy")
    }

    // android: preferences toggles start from the region-aware defaults and lock required categories
    func testPreferencesTogglesStartFromTheRegionAwareDefaultsAndLockRequiredCategories() throws {
        let optIn = ConsentUi.preferences(try read("mobile-config-v1-de.json"), stored: nil)
        XCTAssertEqual(optIn.categories.map(\.id), ["necessary", "analytics", "marketing", "preferences"])
        let necessary = try XCTUnwrap(optIn.categories.first)
        XCTAssertTrue(necessary.locked && necessary.checked)
        XCTAssertEqual(necessary.name, "Notwendig")
        XCTAssertEqual(
            optIn.choices(),
            ["necessary": true, "analytics": false, "marketing": false, "preferences": false],
            "opt-in regions start every optional category off, like the web preferences modal"
        )

        let optOut = ConsentUi.preferences(try read("mobile-config-v1-us-ca.json"), stored: nil)
        XCTAssertEqual(optOut.choices()["preferences"], true, "opt-out regions pre-enable default-enabled categories")
    }

    // android: preferences reflect a stored user choice but not an auto-grant
    func testPreferencesReflectAStoredUserChoiceButNotAnAutoGrant() throws {
        let config = try read("mobile-config-v1-de.json")
        let stored = ConsentState(
            consentId: "c",
            choices: ["necessary": true, "analytics": true, "marketing": false],
            decidedAtEpochMs: 0,
            consentRevision: 3,
            configHash: "h",
            regionalRuleId: "eu-gdpr",
            language: "de",
            method: .custom
        )
        let model = ConsentUi.preferences(config, stored: stored)
        XCTAssertEqual(model.choices()["analytics"], true)
        XCTAssertEqual(model.choices()["preferences"], false, "an undecided category starts off in an opt-in region")
        XCTAssertEqual(model.choices()["marketing"], false)

        let autoGrant = ConsentState(
            consentId: "c",
            choices: stored.choices,
            decidedAtEpochMs: 0,
            consentRevision: 3,
            configHash: "h",
            regionalRuleId: "eu-gdpr",
            language: "de",
            method: .autoGrant
        )
        XCTAssertEqual(ConsentUi.preferences(config, stored: autoGrant).choices()["analytics"], false)
    }

    // android: an opt-in region never pre-ticks an optional category, even if the config says so
    func testAnOptInRegionNeverPreTicksAnOptionalCategoryEvenIfTheConfigSaysSo() throws {
        // A config from a server that still sent defaultEnabled: true in an opt-in region.
        let legacy = try MobileConfig.parse(
            Fixtures.deJson.replacingOccurrences(of: "\"defaultEnabled\": false", with: "\"defaultEnabled\": true")
        )
        XCTAssertTrue(legacy.categories.allSatisfy { $0.defaultEnabled })
        XCTAssertEqual(
            ConsentUi.preferences(legacy, stored: nil).choices(),
            ["necessary": true, "analytics": false, "marketing": false, "preferences": false]
        )
    }

    // android: toggle changes unlocked categories only, and unscoped categories are locked on
    func testToggleChangesUnlockedCategoriesOnlyAndUnscopedCategoriesAreLockedOn() throws {
        let scoped = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["regional.scopedCategories": ["marketing"]]))
        let model = ConsentUi.preferences(scoped, stored: nil)
        let analytics = try XCTUnwrap(model.categories.first { $0.id == "analytics" })
        XCTAssertTrue(analytics.locked && analytics.checked)
        let toggled = model.toggle("necessary", checked: false).toggle("marketing", checked: true).toggle("analytics", checked: false)
        XCTAssertEqual(toggled.choices(), ["necessary": true, "analytics": true, "marketing": true, "preferences": true])
    }

    // android: rich text handles the allowed markup and nothing else
    func testRichTextHandlesTheAllowedMarkupAndNothingElse() {
        let text = RichText.parse(
            "Hi <b>bold <i>both</i></b><br>line &amp; <a href='javascript:alert(1)'>bad</a> " +
                "<a href=\"mailto:dpo@example.com\">mail</a><script>x()</script><p>para</p>"
        )
        XCTAssertEqual(text.plainText, "Hi bold both\nline & bad mailx()para")
        XCTAssertEqual(text.spans.filter { $0.text.hasPrefix("bold") || $0.text == "both" }.map(\.bold), [true, true])
        XCTAssertEqual(text.spans.first { $0.text == "both" }?.italic, true)
        let bad = text.spans.filter { $0.text.contains("bad") }
        XCTAssertEqual(bad.count, 1)
        XCTAssertNil(bad.first?.url, "javascript: links are dropped")
        XCTAssertEqual(text.spans.first { $0.text == "mail" }?.url, "mailto:dpo@example.com")
        XCTAssertEqual(RichText.parse("&#0; &#xZZ; &unknown;").plainText, "&#0; &#xZZ; &unknown;", "invalid entities stay as text")
    }

    // android: a missing privacy policy or an unsafe one is not linked
    func testAMissingPrivacyPolicyOrAnUnsafeOneIsNotLinked() throws {
        let noLink = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["links": ["privacyPolicyUrl": "javascript:x"]]))
        XCTAssertNil(ConsentUi.banner(noLink).privacyPolicyUrl)
        let blankName = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["consentMode.enabled": false]))
        XCTAssertEqual(ConsentUi.preferences(blankName, stored: nil).categories.first?.name, "Notwendig")
    }
}
