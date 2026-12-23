import XCTest
@testable import CookieBeam

/// Mirrors `ConsentDeciderTest.kt` (Android). Each test names its Android counterpart.
final class ConsentDeciderTests: XCTestCase {
    private let now: Int64 = 1_700_000_000_000
    private let config = Fixtures.de

    private func stored(
        choices: [String: Bool] = ["necessary": true, "analytics": true, "marketing": false, "preferences": false],
        decidedAt: Int64? = nil,
        revision: Int = 3,
        rule: String? = "eu-gdpr",
        method: ConsentMethod = .custom
    ) -> ConsentState {
        ConsentState(
            consentId: "id",
            choices: choices,
            decidedAtEpochMs: decidedAt ?? now - Fixtures.dayMs,
            consentRevision: revision,
            configHash: "hash",
            regionalRuleId: rule,
            language: "de",
            method: method
        )
    }

    // android: no stored consent needs the banner
    func testNoStoredConsentNeedsTheBanner() {
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: nil, now: now).reason, .noStoredConsent)
    }

    // android: a valid decision is up to date
    func testAValidDecisionIsUpToDate() {
        let decision = ConsentDecider.evaluate(config, stored: stored(), now: now)
        XCTAssertEqual(decision.reason, .upToDate)
        XCTAssertFalse(decision.needsBanner)
    }

    // android: a revision change asks again
    func testARevisionChangeAsksAgain() {
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: stored(revision: 2), now: now).reason, .revisionChanged)
    }

    // android: a regional rule change asks again
    func testARegionalRuleChangeAsksAgain() {
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: stored(rule: nil), now: now).reason, .regionalRuleChanged)
        XCTAssertEqual(ConsentDecider.evaluate(Fixtures.usCa, stored: stored(), now: now).reason, .regionalRuleChanged)
    }

    // android: expiry uses the banner lifetime, or the region's override
    func testExpiryUsesTheBannerLifetimeOrTheRegionsOverride() {
        let justBefore = stored(decidedAt: now - 182 * Fixtures.dayMs + 1)
        let atExpiry = stored(decidedAt: now - 182 * Fixtures.dayMs)
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: justBefore, now: now).reason, .upToDate)
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: atExpiry, now: now).reason, .expired)

        let ca = Fixtures.usCa
        let caStored = stored(decidedAt: now - 200 * Fixtures.dayMs, rule: "us-ca")
        XCTAssertEqual(ConsentDecider.evaluate(ca, stored: caStored, now: now).reason, .upToDate, "California keeps consent for 365 days")
    }

    // android: a new optional category asks again, unless the region does not scope it
    func testANewOptionalCategoryAsksAgainUnlessTheRegionDoesNotScopeIt() throws {
        let withoutPreferences = stored(choices: ["necessary": true, "analytics": true, "marketing": false])
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: withoutPreferences, now: now).reason, .newCategories)

        let scoped = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["regional.scopedCategories": ["analytics", "marketing"]]))
        XCTAssertEqual(ConsentDecider.evaluate(scoped, stored: withoutPreferences, now: now).reason, .upToDate)
    }

    // android: a hidden region never shows the banner, and a stored auto-grant does not count as a decision elsewhere
    func testAHiddenRegionNeverShowsTheBannerAndAStoredAutoGrantDoesNotCountAsADecisionElsewhere() throws {
        let hidden = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, [
            "regional.showBanner": false,
            "regional.ruleId": "jp-hidden",
            "regional.defaultGrantedCategories": ["necessary", "analytics"],
        ]))
        XCTAssertEqual(ConsentDecider.evaluate(hidden, stored: nil, now: now).reason, .hiddenRegion)
        XCTAssertEqual(ConsentDecider.effectiveGrantedCategories(hidden, stored: nil, now: now), ["necessary", "analytics"])

        let autoGrant = stored(method: .autoGrant)
        XCTAssertEqual(ConsentDecider.evaluate(config, stored: autoGrant, now: now).reason, .autoGrantNotApplicable)
    }

    // android: effective categories follow a valid decision, else the regional default
    func testEffectiveCategoriesFollowAValidDecisionElseTheRegionalDefault() {
        XCTAssertEqual(ConsentDecider.effectiveGrantedCategories(config, stored: stored(), now: now), ["necessary", "analytics"])
        XCTAssertEqual(ConsentDecider.effectiveGrantedCategories(config, stored: nil, now: now), ["necessary"])
        XCTAssertEqual(ConsentDecider.effectiveGrantedCategories(config, stored: stored(revision: 1), now: now), ["necessary"], "stale consent is not honoured")
        XCTAssertEqual(ConsentDecider.effectiveGrantedCategories(Fixtures.usCa, stored: nil, now: now), ["necessary", "preferences"], "opt-out pre-grants")
    }

    // android: unscoped categories are always effective
    func testUnscopedCategoriesAreAlwaysEffective() throws {
        let scoped = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["regional.scopedCategories": ["marketing"]]))
        XCTAssertEqual(ConsentDecider.effectiveGrantedCategories(scoped, stored: nil, now: now), ["necessary", "analytics", "preferences"])
        XCTAssertTrue(ConsentDecider.isScoped(scoped, categoryId: "marketing"))
        XCTAssertFalse(ConsentDecider.isScoped(scoped, categoryId: "analytics"))
        let unscopedNull = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["regional.scopedCategories": Fixtures.null]))
        XCTAssertTrue(ConsentDecider.isScoped(unscopedNull, categoryId: "analytics"))
    }
}
