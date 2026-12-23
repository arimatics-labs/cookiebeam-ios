#if canImport(JavaScriptCore)
import Foundation
import XCTest
@testable import CookieBeam

final class KeyStoreRepairTests: TcfPlatformTest {
    func testTvStoreWritesReadsAndClearsOnlyItsGppSection() throws {
        let suite = "cookiebeam-tv-store-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tvStore = UserDefaultsInAppKeyStore(defaults: defaults, tv: true,
            readJournal: { .readable("journal") }, writeJournal: { _ in })
        defaults.set("unrelated", forKey: "IABGPP_7_String")
        let keys: [String: TcfValue] = ["IABTCF_TCString": .text("tc"), "IABGPP_2_TCString": .text("tc")]
        try tvStore.commitPublic(KeyWritePlan.make([], keys, tv: true))
        XCTAssertEqual(try tvStore.readPublic().compactMapValues { $0 }, keys)
        XCTAssertThrowsError(try tvStore.commitPublic(.init(remove: ["IABGPP_7_String"], set: [])))
        XCTAssertEqual(try tvStore.readPublic().compactMapValues { $0 }, keys)
        try tvStore.commitPublic(KeyWritePlan.make(Set(keys.keys), [:], tv: true))
        XCTAssertTrue(try tvStore.readPublic().compactMapValues { $0 }.isEmpty)
        XCTAssertNil(defaults.object(forKey: "IABGPP_2_TCString"))
        XCTAssertEqual(defaults.string(forKey: "IABGPP_7_String"), "unrelated")
    }
    func testPhoneStoreRejectsTvWritesWithoutMutation() throws {
        let suite = "cookiebeam-phone-store-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let phoneStore = UserDefaultsInAppKeyStore(defaults: defaults,
            readJournal: { .readable("journal") }, writeJournal: { _ in })
        let keys: [String: TcfValue] = ["IABTCF_TCString": .text("tc"), "IABGPP_2_TCString": .text("tc")]
        XCTAssertThrowsError(try phoneStore.commitPublic(KeyWritePlan.make([], keys, tv: true)))
        XCTAssertTrue(try phoneStore.readPublic().compactMapValues { $0 }.isEmpty)
        XCTAssertNil(defaults.object(forKey: "IABTCF_TCString"))
        XCTAssertNil(defaults.object(forKey: "IABGPP_2_TCString"))
        defaults.set("foreign", forKey: "IABGPP_2_TCString")
        XCTAssertThrowsError(try phoneStore.commitPublic(.init(remove: ["IABGPP_2_TCString"], set: [])))
        XCTAssertEqual(defaults.string(forKey: "IABGPP_2_TCString"), "foreign")
    }
    func testInterruptedGenerationRepairsBeforeReturningCurrent() throws {
        try launch(); try act(.acceptAll)
        let expected = try publicValues()
        var pending = try JSONDecoder().decode(TcfJournal.self, from: Data(XCTUnwrap(journal).utf8))
        pending.keysCommittedGeneration = pending.generation - 1
        journal = String(decoding: try JSONEncoder().encode(pending), as: UTF8.self)
        UserDefaults.standard.removeObject(forKey: "IABTCF_PurposeConsents")
        UserDefaults.standard.set("partial", forKey: "IABTCF_TCString")
        lifecycle = TcfLifecycle(store, codec: codec, identity: { 4095 })
        XCTAssertEqual(try launch().status, .current)
        XCTAssertEqual(try publicValues(), expected)
        let committed = try JSONDecoder().decode(TcfJournal.self, from: Data(XCTUnwrap(journal).utf8))
        XCTAssertEqual(committed.generation, committed.keysCommittedGeneration)
    }
    func testForeignPublisherRestrictionsAdditionalConsentRemovedBeforeInitialLayer() throws {
        let foreign = ["IABTCF_PublisherConsent", "IABTCF_PublisherRestrictions1", "IABTCF_AddtlConsent", "IABTCF_UnknownFutureKey", "IABTCF_TCString"]
        for key in foreign { UserDefaults.standard.set("foreign", forKey: key) }
        UserDefaults.standard.set(99, forKey: "IABTCF_CmpSdkID")
        XCTAssertEqual(try launch().status, .awaitingAction)
        XCTAssertEqual(Set(try publicValues().keys), ["IABTCF_CmpSdkID", "IABTCF_CmpSdkVersion", "IABTCF_gdprApplies"])
        try act(.rejectAll)
        for key in ["IABTCF_PublisherConsent", "IABTCF_UnknownFutureKey"] { XCTAssertNil(UserDefaults.standard.object(forKey: key)) }
    }
    func testUnreadablePrivateStorePreservesEveryPublicValue() throws {
        UserDefaults.standard.set("foreign", forKey: "IABTCF_TCString")
        let before = try publicValues(); unreadable = true
        XCTAssertEqual(try launch().status, .notReady)
        XCTAssertEqual(try publicValues(), before)
        XCTAssertThrowsError(try act(.acceptAll))
        XCTAssertEqual(try publicValues(), before)
    }
    func testPrivateWriteFailurePreventsPublicMutation() throws {
        failJournal = true
        XCTAssertEqual(try launch().status, .notReady)
        XCTAssertTrue(try publicValues().isEmpty)
    }
    // Was testWrongTypedForeignValueFailsClosedUntilCoreCanRepresentUnknownTypes. Failing closed by
    // throwing left the lifecycle not-ready forever, and clearTcfKeys() could not recover because it
    // reads the keys first. A wrongly typed owned value is now absent (no consent signal) and removed,
    // as on Android; the app's own keys stay untouched.
    func testWrongTypedOwnedValueIsRemovedAndNeverBlocksLifecycle() throws {
        UserDefaults.standard.set(["foreign"], forKey: "IABTCF_UnknownFutureKey")
        UserDefaults.standard.set(true, forKey: "IABTCF_gdprApplies")
        UserDefaults.standard.set(1.5, forKey: "IABTCF_PolicyVersion")
        UserDefaults.standard.set(true, forKey: "app_unrelated_flag")
        defer { UserDefaults.standard.removeObject(forKey: "app_unrelated_flag") }
        XCTAssertEqual(try launch().status, .awaitingAction)
        XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_UnknownFutureKey"))
        XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_PolicyVersion"))
        XCTAssertEqual(UserDefaults.standard.object(forKey: "IABTCF_gdprApplies") as? Int, 1)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "IABTCF_CmpSdkID"), 4095)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "app_unrelated_flag") as? Bool, true)
        try act(.rejectAll)
        // A later wrong type over a key we wrote never blocks clear().
        UserDefaults.standard.set(false, forKey: "IABTCF_TCString")
        try lifecycle.clear()
        XCTAssertTrue(try publicValues().isEmpty)
        XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_TCString"))
        XCTAssertEqual(UserDefaults.standard.object(forKey: "app_unrelated_flag") as? Bool, true)
    }
    func testExpiredRecordRemovedWhileOffline() throws {
        try launch(); try act(.acceptAll)
        let expired = TcfFixture.now + 396 * 86_400_000
        let decision = lifecycle.refresh(nil, nil, now: expired, fetchedAt: nil, latest: nil)
        XCTAssertEqual(decision.status, .notReady)
        XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_TCString"))
    }
}
#endif
