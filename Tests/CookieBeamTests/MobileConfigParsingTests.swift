import XCTest
@testable import CookieBeam

/// Mirrors `MobileConfigParsingTest.kt` (Android). Each test names its Android counterpart.
final class MobileConfigParsingTests: XCTestCase {
    // android: categoryOnlyParsingIgnoresTcf
    func testCategoryOnlyParsingIgnoresTcf() throws {
        let extra = Fixtures.json(#"{"enabled":true,"settingsVersion":999,"future":[1,2]}"#)
        let parsed = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["tcf": extra]))
        XCTAssertEqual(Fixtures.de, parsed)
    }

    // android: parses the server-generated DE fixture
    func testParsesTheServerGeneratedDeFixture() throws {
        let config = Fixtures.de
        XCTAssertEqual(config.schemaVersion, 1)
        XCTAssertEqual(config.banner.publicId, "6f1c2b8e-3a4d-4e5f-9a0b-1c2d3e4f5a6b")
        XCTAssertEqual(config.banner.id, "123e4567-e89b-42d3-a456-426614174000")
        XCTAssertEqual(config.environment, EnvironmentInfo(slug: "production", isProduction: true))
        XCTAssertEqual(config.version.number, 12)
        XCTAssertEqual(config.version.consentRevision, 3)
        XCTAssertEqual(config.version.configHash.count, 64)
        XCTAssertEqual(config.consent.expiresAfterDays, 182)
        XCTAssertEqual(config.language.resolved, "de")
        XCTAssertEqual(config.language.available, ["de", "en", "es", "fr"])
        XCTAssertEqual(config.texts.banner.title, "Ihre Privatsphäre (DSGVO)")
        XCTAssertEqual(config.texts.banner.rejectAll, "Alle ablehnen")
        XCTAssertEqual(config.texts.preferences.save, "Auswahl speichern")

        XCTAssertEqual(config.categories.map(\.id), ["necessary", "analytics", "marketing", "preferences"])
        XCTAssertEqual(config.requiredCategoryIds, ["necessary"])
        let marketing = try XCTUnwrap(config.category("marketing"))
        XCTAssertEqual(marketing.name, "Marketing")
        XCTAssertEqual(marketing.consentModeKeyValues, [.adStorage, .adUserData, .adPersonalization])
        // Enabled by default on the banner, but DE is an opt-in region: the toggle starts off.
        XCTAssertFalse(try XCTUnwrap(config.category("preferences")).defaultEnabled)

        XCTAssertEqual(config.regional.ruleId, "eu-gdpr")
        XCTAssertEqual(config.regional.frameworkId, "gdpr")
        XCTAssertEqual(config.regional.consentModel, .optIn)
        XCTAssertTrue(config.regional.showBanner)
        XCTAssertEqual(config.regional.defaultGrantedCategories, ["necessary"])
        XCTAssertNil(config.regional.scopedCategories)
        XCTAssertEqual(config.effectiveExpiryDays, 182)

        XCTAssertTrue(config.consentMode.enabled)
        let defaults = config.consentMode.defaults
        XCTAssertTrue(defaults.isGranted(.securityStorage))
        XCTAssertFalse(defaults.isGranted(.analyticsStorage))
        XCTAssertEqual(config.links.privacyPolicyUrl, "https://example.com/privacy")
    }

    // android: parses the California opt-out fixture
    func testParsesTheCaliforniaOptOutFixture() {
        let config = Fixtures.usCa
        XCTAssertEqual(config.regional.consentModel, .optOut)
        XCTAssertEqual(config.regional.ruleId, "us-ca")
        XCTAssertEqual(config.regional.region, "CA")
        XCTAssertEqual(config.regional.consentExpiryDays, 365)
        XCTAssertEqual(config.effectiveExpiryDays, 365)
        XCTAssertEqual(config.regional.privacySignalMode, "hard_optout")
        XCTAssertTrue(config.regional.showDoNotSellLink)
        XCTAssertEqual(config.regional.defaultGrantedCategories, ["necessary", "preferences"])
        XCTAssertEqual(config.language.resolved, "en")
    }

    // android: ignores unknown fields and tolerates unknown enum-like values
    func testIgnoresUnknownFieldsAndToleratesUnknownEnumLikeValues() throws {
        let json = Fixtures.edit(Fixtures.deJson, [
            "futureField": "x",
            "regional.consentModel": "something-new",
            "categories": Fixtures.json(
                #"[{"id":"necessary","required":true,"defaultEnabled":true,"name":"N","consentModeKeys":["security_storage","future_storage"],"extra":1}]"#
            ),
        ])
        let config = try MobileConfig.parse(json)
        XCTAssertEqual(config.regional.consentModel, .optIn, "unknown model reads as the protective opt-in")
        XCTAssertEqual(config.categories.first?.consentModeKeyValues, [.securityStorage])
        XCTAssertEqual(config.categories.count, 1)
        XCTAssertEqual(config.categories.first?.description, "")
    }

    // android: rejects other schema versions
    func testRejectsOtherSchemaVersions() {
        XCTAssertThrowsError(try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["schemaVersion": 2]))) { error in
            XCTAssertTrue(String(describing: error).contains("schemaVersion 2"), "\(error)")
        }
    }

    // android: rejects malformed or incomplete documents
    func testRejectsMalformedOrIncompleteDocuments() {
        XCTAssertThrowsError(try MobileConfig.parse("{")) { XCTAssertTrue($0 is ConfigParseError) }
        XCTAssertThrowsError(try MobileConfig.parse(#"{"schemaVersion":1}"#)) { XCTAssertTrue($0 is ConfigParseError) }
        XCTAssertThrowsError(try MobileConfig.parse("[]")) { XCTAssertTrue($0 is ConfigParseError) }
    }

    // android: consent state round-trips and corrupt storage reads as absent
    func testConsentStateRoundTripsAndCorruptStorageReadsAsAbsent() {
        let state = ConsentState(
            consentId: "id-1",
            choices: ["necessary": true, "analytics": false],
            decidedAtEpochMs: 1_000,
            consentRevision: 3,
            configHash: "h",
            regionalRuleId: "eu-gdpr",
            language: "de",
            method: .custom
        )
        XCTAssertEqual(ConsentState.fromJson(state.toJson()), state)
        XCTAssertNil(ConsentState.fromJson(nil))
        XCTAssertNil(ConsentState.fromJson("not json"))
        XCTAssertNil(ConsentState.fromJson(state.toJson().replacingOccurrences(of: "\"schema\":1", with: "\"schema\":99")))
    }

    // ios-only: the persisted state uses the Android field names and method values
    func testPersistedStateUsesTheAndroidFormat() throws {
        let android = #"{"consentId":"id-1","choices":{"necessary":true},"decidedAtEpochMs":1000,"consentRevision":3,"configHash":"h","regionalRuleId":"eu-gdpr","language":"de","method":"ACCEPT_ALL","schema":1}"#
        let state = try XCTUnwrap(ConsentState.fromJson(android))
        XCTAssertEqual(state.method, .acceptAll)
        XCTAssertTrue(state.toJson().contains(#""method":"ACCEPT_ALL""#))
        // `schema` defaults to 1 when absent, like the Kotlin default value.
        XCTAssertNotNil(ConsentState.fromJson(android.replacingOccurrences(of: #","schema":1"#, with: "")))
    }

    // #5953: the banner's design reaches the app; a malformed design drops only the design.
    // android: readsTheAppearanceAndDropsAMalformedOne
    func testReadsTheAppearanceAndDropsAMalformedOne() throws {
        let appearance = try XCTUnwrap(Fixtures.de.appearance)
        XCTAssertNotNil(Appearance.rgb(appearance.background))
        XCTAssertNotNil(Appearance.rgb(appearance.primaryButton?.background))
        XCTAssertNil(Appearance.rgb("tomato"))
        XCTAssertNil(Appearance.rgb("#12345"))
        let broken = Fixtures.deJson.replacingOccurrences(of: #""appearance": {"#, with: #""appearance": [1], "x": {"#)
        let parsed = try MobileConfig.parse(broken)
        XCTAssertNil(parsed.appearance)
        XCTAssertEqual(parsed.banner, Fixtures.de.banner)
    }

    // Codex P2 on train 52: a dark banner's white links were the tint of the whole sheet, so they
    // landed on the light system list and navigation bar. Links now come only with the banner
    // background they were designed for, and only when readable on it.
    // ios-only: Android draws links only inside its own banner views
    func testSheetLinksOnlyComeWithTheBannerBackgroundTheyAreReadableOn() {
        let dark = Appearance(background: "#0b1f3a", title: "#ffffff", link: "#ffffff")
        let colors = dark.sheetColors
        let bg = try! XCTUnwrap(colors.background), link = try! XCTUnwrap(colors.link)
        XCTAssertGreaterThanOrEqual(link.contrast(with: bg), 4.5)
        // No usable background (unreadable title): no link color either, the system look stays.
        XCTAssertNil(Appearance(background: "#0b1f3a", title: "#102030", link: "#ffffff").sheetColors.link)
        XCTAssertNil(Appearance(link: "#ffffff").sheetColors.link)
        // A link that is hard to read on the banner background is dropped.
        XCTAssertNil(Appearance(background: "#ffffff", title: "#111111", link: "#eeeeee").sheetColors.link)
    }
}
