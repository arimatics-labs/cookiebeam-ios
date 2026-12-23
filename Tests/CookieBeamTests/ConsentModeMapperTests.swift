import XCTest
@testable import CookieBeam

/// Mirrors `ConsentModeMapperTest.kt` (Android). Each test names its Android counterpart.
final class ConsentModeMapperTests: XCTestCase {
    private let config = Fixtures.de

    // android: necessary only grants security storage
    func testNecessaryOnlyGrantsSecurityStorage() {
        let state = ConsentModeMapper.forCategories(config, granted: ["necessary"])
        XCTAssertEqual(state.toWireMap(), [
            "ad_storage": "denied",
            "ad_user_data": "denied",
            "ad_personalization": "denied",
            "analytics_storage": "denied",
            "functionality_storage": "denied",
            "personalization_storage": "denied",
            "security_storage": "granted",
        ])
    }

    // android: all categories grant every key, preferences also grants functionality without a functional category
    func testAllCategoriesGrantEveryKeyPreferencesAlsoGrantsFunctionalityWithoutAFunctionalCategory() {
        let state = ConsentModeMapper.forCategories(config, granted: Set(config.categories.map(\.id)))
        XCTAssertEqual(state.grantedKeys, Set(ConsentModeKey.allCases))
        let prefsOnly = ConsentModeMapper.forCategories(config, granted: ["preferences"])
        XCTAssertEqual(prefsOnly.grantedKeys, [.personalizationStorage, .functionalityStorage])
    }

    // android: marketing maps to the three ad keys
    func testMarketingMapsToTheThreeAdKeys() {
        let state = ConsentModeMapper.forCategories(config, granted: ["marketing"])
        XCTAssertEqual(state.grantedKeys, [.adStorage, .adUserData, .adPersonalization])
    }

    // android: firebase map carries only the four types Firebase Analytics accepts
    func testFirebaseMapCarriesOnlyTheFourTypesFirebaseAnalyticsAccepts() {
        let state = ConsentModeMapper.forCategories(config, granted: ["necessary", "analytics"])
        // iOS keys by the `ConsentType` raw value; Android by the constant name.
        XCTAssertEqual(state.toFirebaseConsent(), [
            "ad_storage": false,
            "ad_user_data": false,
            "ad_personalization": false,
            "analytics_storage": true,
        ])
        XCTAssertEqual(
            ConsentModeKey.allCases.compactMap(\.firebaseTypeName),
            ["AD_STORAGE", "AD_USER_DATA", "AD_PERSONALIZATION", "ANALYTICS_STORAGE"]
        )
    }

    // android: unknown categories grant nothing and the enabled flag is carried
    func testUnknownCategoriesGrantNothingAndTheEnabledFlagIsCarried() throws {
        let disabled = try MobileConfig.parse(Fixtures.edit(Fixtures.deJson, ["consentMode.enabled": false]))
        let state = ConsentModeMapper.forCategories(disabled, granted: ["does-not-exist"])
        XCTAssertFalse(state.enabled)
        XCTAssertEqual(state.grantedKeys, [])
    }

    // ios-only: App Tracking Transparency denial vetoes only the ad keys
    func testTrackingAuthorizationLimitsOnlyTheAdKeys() {
        let all = ConsentModeMapper.forCategories(config, granted: Set(config.categories.map(\.id)))
        XCTAssertEqual(all.limitedByTrackingAuthorization(true), all)
        let limited = all.limitedByTrackingAuthorization(false)
        XCTAssertEqual(limited.grantedKeys, [.analyticsStorage, .functionalityStorage, .personalizationStorage, .securityStorage])
        XCTAssertEqual(limited.enabled, all.enabled)
    }
}
