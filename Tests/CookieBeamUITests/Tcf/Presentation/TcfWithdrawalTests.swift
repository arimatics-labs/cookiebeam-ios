#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI
final class TcfWithdrawalTests: TcfPlatformTest {
    @MainActor func testWithdrawScreenTwoClearsConsentButKeepsUnobjectedLi() async throws {
        try launch(); try act(.acceptAll)
        let purposeLi = lifecycle.data?.purposeLegitimateInterests
        let vendorLi = lifecycle.data?.vendorLegitimateInterests
        var snapshot = TcfActionRoutingTests.snapshot()
        snapshot.savedChoices = try codec.decode(XCTUnwrap(lifecycle.data?.tcString)).choices
        let model = TcfUiSession(snapshot: snapshot, reopened: true, isCurrent: { true }, commit: { action, screen in
            _ = try self.act(action, screen: screen)
        }, finish: {})
        await model.perform(.withdrawAll, screen: 2)
        XCTAssertEqual(lifecycle.data?.purposeConsents, [])
        XCTAssertEqual(lifecycle.data?.vendorConsents, [])
        XCTAssertEqual(lifecycle.data?.specialFeatureOptins, [])
        XCTAssertEqual(lifecycle.data?.purposeLegitimateInterests, purposeLi)
        XCTAssertEqual(lifecycle.data?.vendorLegitimateInterests, vendorLi)
        XCTAssertEqual(try codec.call("decode", XCTUnwrap(lifecycle.data?.tcString))["consentScreen"] as? Int, 2)
        XCTAssertEqual(lifecycle.record?.method, "withdraw_all")
    }
    /// Stale GVL, offline: the real encoder and the real standard-defaults writer withdraw with the
    /// cached GVL, and the status stays not-ready.
    func testStaleGvlWithdrawalUsesTheRealEncoderAndNeverGrants() throws {
        try launch(); try act(.acceptAll)
        let accepted = try XCTUnwrap(UserDefaults.standard.string(forKey: "IABTCF_TCString"))
        let stale = lifecycle.refresh(try TcfFixture.config(), try TcfFixture.gvl(), now: TcfFixture.now,
                                      fetchedAt: TcfFixture.now - 8 * 86_400_000, latest: 100)
        XCTAssertEqual(stale.status, .notReady)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_TCString"), accepted)
        XCTAssertThrowsError(try act(.acceptAll, screen: 2))
        let record = try XCTUnwrap(try lifecycle.withdraw(now: TcfFixture.now, screen: 2, language: "en"))
        XCTAssertEqual(record.method, "withdraw_all")
        let tc = try XCTUnwrap(UserDefaults.standard.string(forKey: "IABTCF_TCString"))
        XCTAssertEqual(tc, record.tcString); XCTAssertNotEqual(tc, accepted)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_PurposeConsents")?.contains("1"), false)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_VendorConsents")?.contains("1"), false)
        XCTAssertEqual(lifecycle.decision.status, .notReady)
    }
}
#endif
