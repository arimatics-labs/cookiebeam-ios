#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

final class ResurfacingTests: TcfPlatformTest {
    func testValidRecordRestoresUnchangedAndApplicabilityRoundTripKeepsChoice() throws {
        try launch(); try act(.acceptAll)
        let before = try publicValues()
        lifecycle = TcfLifecycle(store, codec: codec, identity: { 4095 })
        XCTAssertEqual(try launch().status, .current)
        XCTAssertEqual(try publicValues(), before)
        var raw = try TcfFixture.config().raw; raw["gdprApplies"] = false
        let outside = try XCTUnwrap(TcfConfig.parse(String(decoding: JSONSerialization.data(withJSONObject: raw), as: UTF8.self)))
        XCTAssertEqual(lifecycle.refresh(outside, try TcfFixture.gvl(), now: TcfFixture.now, fetchedAt: TcfFixture.now, latest: 100).status, .notApplicable)
        XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_TCString"))
        XCTAssertEqual(try launch().status, .current)
        XCTAssertEqual(try publicValues(), before)
    }
    func testInvalidRecordsRemoveConsentBeforeResurfacing() throws {
        for reason in ["corrupt", "cmp-id", "policy-version", "vendor-scope", "expired"] {
            try lifecycle.clear(); try launch(); try act(.acceptAll)
            var config = try TcfFixture.config(); var gvl = try TcfFixture.gvl()
            var now = TcfFixture.now
            if reason == "corrupt" { journal = "{" }
            if reason == "cmp-id" { lifecycle = TcfLifecycle(store, codec: codec, identity: { 4094 }) }
            if reason == "expired" { now += 396 * 86_400_000 }
            if reason == "policy-version" {
                var raw = gvl.raw; raw["tcfPolicyVersion"] = 6
                gvl = try Gvl.parse(String(decoding: JSONSerialization.data(withJSONObject: raw), as: UTF8.self))
            }
            if reason == "vendor-scope" {
                var raw = gvl.raw; var vendors = gvl.vendors
                var extra = try XCTUnwrap(vendors["1"]); extra["id"] = 99; vendors["99"] = extra; raw["vendors"] = vendors
                gvl = try Gvl.parse(String(decoding: JSONSerialization.data(withJSONObject: raw), as: UTF8.self))
                var settings = config.raw; settings["vendorSelection"] = ["mode": "selected", "ids": [1, 2, 3, 5, 99]]
                config = try XCTUnwrap(TcfConfig.parse(String(decoding: JSONSerialization.data(withJSONObject: settings), as: UTF8.self)))
            }
            let result = lifecycle.refresh(config, gvl, now: now, fetchedAt: now, latest: 100)
            XCTAssertEqual(result.reason, reason)
            XCTAssertEqual(result.status, .awaitingAction)
            XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_TCString"))
            lifecycle = TcfLifecycle(store, codec: codec, identity: { 4095 })
        }
    }
    @MainActor func testReopenAndCloseDoesNotWriteDraftOrTouchKeys() async throws {
        try launch(); try act(.acceptAll)
        let before = try publicValues(); let privateBefore = journal
        var snapshot = TcfActionRoutingTests.snapshot()
        snapshot.savedChoices = try codec.decode(XCTUnwrap(lifecycle.data?.tcString)).choices
        var finished = false
        let model = TcfUiSession(snapshot: snapshot, reopened: true, isCurrent: { true }, commit: { _, _ in XCTFail("Close must not commit") }, finish: { finished = true })
        XCTAssertEqual(model.page, .secondary)
        model.binding(\.purposeConsents, id: 1).wrappedValue = false
        model.back()
        XCTAssertTrue(finished)
        XCTAssertEqual(try publicValues(), before); XCTAssertEqual(journal, privateBefore)
    }
}
#endif
