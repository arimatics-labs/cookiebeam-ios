#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

final class TcfGranularActionTests: TcfPlatformTest {
    @MainActor func testGranularSaveUsesScreenTwoAndDoesNotCascade() async throws {
        try launch()
        var snapshot = TcfActionRoutingTests.snapshot()
        snapshot.eligibleLiPurposes = [2, 7, 10]; snapshot.eligibleLiVendors = [1, 2, 5]
        snapshot.savedAtpConsents = []
        var finished = false
        let model = TcfUiSession(snapshot: snapshot, reopened: false, isCurrent: { true }, commit: { action, screen in
            _ = try self.act(action, screen: screen)
        }, finish: { finished = true })
        model.binding(\.vendorConsents, id: 1).wrappedValue = true
        model.binding(\.purposeConsents, id: 1).wrappedValue = true
        model.binding(\.purposeConsents, id: 2).wrappedValue = true
        model.binding(\.purposeConsents, id: 2).wrappedValue = false
        XCTAssertEqual(model.choices.vendorConsents, [1], "Purpose changes must not cascade to vendor choices")
        model.binding(\.purposeLegitimateInterests, id: 2, objection: true).wrappedValue = true
        XCTAssertFalse(model.choices.purposeLegitimateInterests.contains(2))
        XCTAssertEqual(model.choices.vendorLegitimateInterests, [1, 2, 5])
        await model.save()
        XCTAssertTrue(finished)
        let tc = try XCTUnwrap(lifecycle.data?.tcString)
        let decoded = try codec.call("decode", tc)
        XCTAssertEqual(decoded["consentScreen"] as? Int, 2)
        XCTAssertEqual(lifecycle.data?.purposeConsents, [1])
        XCTAssertEqual(lifecycle.data?.vendorConsents, [1])
        XCTAssertFalse(lifecycle.data?.purposeLegitimateInterests.contains(2) ?? true)
    }
    @MainActor func testObjectAllPreservesSavedConsentAndClearsBothLiVectors() async throws {
        try launch(); try act(.acceptAll)
        let consent = lifecycle.data?.purposeConsents
        var snapshot = TcfActionRoutingTests.snapshot()
        snapshot.savedChoices = try codec.decode(XCTUnwrap(lifecycle.data?.tcString)).choices
        let model = TcfUiSession(snapshot: snapshot, reopened: true, isCurrent: { true }, commit: { action, screen in
            _ = try self.act(action, screen: screen)
        }, finish: {})
        await model.perform(.objectAll, screen: 2)
        XCTAssertEqual(lifecycle.data?.purposeConsents, consent)
        XCTAssertEqual(lifecycle.data?.purposeLegitimateInterests, [])
        XCTAssertEqual(lifecycle.data?.vendorLegitimateInterests, [])
        XCTAssertEqual(try codec.call("decode", XCTUnwrap(lifecycle.data?.tcString))["consentScreen"] as? Int, 2)
    }
    @MainActor func testAdditionalProviderDraftSurvivesUnrelatedEdits() async {
        var snapshot = TcfActionRoutingTests.snapshot(); snapshot.savedAtpConsents = [42]
        var saved: Set<Int>?
        let model = TcfUiSession(snapshot: snapshot, reopened: true, isCurrent: { true }, commit: { action, _ in
            if case let .save(_, providers) = action { saved = providers }
        }, finish: {})
        model.binding(\.purposeConsents, id: 1).wrappedValue = true
        await model.save()
        XCTAssertEqual(saved, [42])
    }
}
#endif
