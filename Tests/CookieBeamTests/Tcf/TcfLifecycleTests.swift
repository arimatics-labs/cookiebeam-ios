import Foundation
import XCTest
@testable import CookieBeam
final class TcfLifecycleTests: XCTestCase {
    final class Store: TcfPersistence {
        var privateValue: String?
        var unreadable = false
        var failPublic = false
        var writes = 0
        var privateWrites = 0
        var failPrivateAt = -1
        var keys: [String: TcfValue?] = [:]
        func readPrivate() -> TcfPrivateRead { unreadable ? .unreadable : privateValue.map { .readable($0) } ?? .absent }
        func writePrivate(_ value: String) throws { privateWrites += 1; if privateWrites == failPrivateAt { throw CocoaError(.fileWriteUnknown) }; privateValue = value }
        func readPublic() throws -> [String: TcfValue?] { keys }
        func commitPublic(_ plan: KeyWritePlan) throws {
            if failPublic { throw CocoaError(.fileWriteUnknown) }
            writes += 1
            for key in plan.remove { keys.removeValue(forKey: key) }
            for (key, value) in plan.set { keys[key] = value }
        }
    }
    // Linux stub tests the same journal/decision ordering; actual codec is separately gated in JSC.
    final class Codec: TcfCodec {
        func encode(_ input: TcfEncodingInput) throws -> TcfDecoded {
            let data = try JSONEncoder().encode(input.choices)
            let day = input.now / 86400000 * 86400000
            // Strings from the fixture day keep the original shape; a later day is carried after a '.'.
            let tc = data.base64EncodedString() + (day == 1609459200000 ? "" : ".\(day)")
            return .init(tcString: tc, cmpId: 4095, dayMs: day, policy: input.gvl.policy, choices: input.choices)
        }
        func decode(_ tc: String) throws -> TcfDecoded {
            let parts = tc.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2, let data = Data(base64Encoded: String(parts[0])) else { throw CocoaError(.coderReadCorrupt) }
            let day = parts.count == 2 ? Int64(parts[1]) : 1609459200000
            guard let day else { throw CocoaError(.coderReadCorrupt) }
            return .init(tcString: tc, cmpId: 4095, dayMs: day, policy: 5, choices: try JSONDecoder().decode(TcfChoices.self, from: data))
        }
        func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] {
            var result: [String: TcfValue] = ["IABTCF_CmpSdkID": .integer(4095), "IABTCF_CmpSdkVersion": .integer(3), "IABTCF_gdprApplies": .integer(1), "IABTCF_TCString": .text(decoded.tcString)]
            if let ac { result["IABTCF_AddtlConsent"] = .text(ac) }
            return result
        }
    }
    // android: markerFailureNeverAcknowledgesLogUntilRecovery
    func testMarkerFailureNeverAcknowledgesLogUntilRecovery() throws {
        let store = Store(); let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        store.failPrivateAt = store.privateWrites + 3
        XCTAssertThrowsError(try controller.act(.acceptAll, now: now, screen: 1, language: "en"))
        XCTAssertTrue(store.keys.keys.contains("IABTCF_TCString"))
        XCTAssertNil(controller.pendingLogRecord)
        let restarted = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        XCTAssertEqual(restarted.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .current)
        let record = try XCTUnwrap(restarted.pendingLogRecord)
        store.failPrivateAt = store.privateWrites + 1
        XCTAssertThrowsError(try restarted.acknowledgeLog(tcString: record.tcString, decidedAt: record.decidedAt))
        XCTAssertNotNil(restarted.pendingLogRecord)
        try restarted.acknowledgeLog(tcString: record.tcString, decidedAt: record.decidedAt)
        XCTAssertNil(restarted.pendingLogRecord)
    }
    private let now: Int64 = 1609459200000
    private func config() -> TcfConfig { TcfConfig.parse(Fixtures.read("tcf/configs/validation-staging.json"))! }
    private func gvl() throws -> Gvl { try Gvl.parse(Fixtures.read("tcf/gvl/synthetic-v100.json")) }
    // android: lifecycleRepairsInterruptedGenerationAndPreservesUnreadableKeys
    func testLifecycleRepairsInterruptedGenerationAndPreservesUnreadableKeys() throws {
        let store = Store(); let codec = Codec()
        let controller = TcfLifecycle(store, codec: codec, identity: { 4095 })
        XCTAssertEqual(controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .awaitingAction)
        XCTAssertEqual(Set(store.keys.keys), ["IABTCF_CmpSdkID", "IABTCF_CmpSdkVersion", "IABTCF_gdprApplies"])
        store.failPublic = true
        XCTAssertThrowsError(try controller.act(.acceptAll, now: now, screen: 1, language: "en"))
        XCTAssertNotNil(store.privateValue)
        store.failPublic = false
        let restarted = TcfLifecycle(store, codec: codec, identity: { 4095 })
        XCTAssertEqual(restarted.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .current)
        XCTAssertTrue(store.keys.keys.contains("IABTCF_TCString"))
        let before = store.keys; let writes = store.writes
        XCTAssertEqual(restarted.refresh(config(), nil, now: now, fetchedAt: nil, latest: 100).status, .notReady)
        XCTAssertEqual(store.keys, before); XCTAssertEqual(store.writes, writes)
        store.unreadable = true
        XCTAssertEqual(restarted.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .notReady)
        XCTAssertEqual(store.keys, before); XCTAssertEqual(store.writes, writes)
    }
    // android: lifecycleRejectRetainsLiAndExpiryIsLocal
    func testLifecycleRejectRetainsLiAndExpiryIsLocal() throws {
        let store = Store(); let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        _ = try controller.act(.rejectAll, now: now, screen: 1, language: "en")
        XCTAssertTrue(controller.data!.purposeConsents.isEmpty)
        XCTAssertFalse(controller.data!.purposeLegitimateInterests.isEmpty)
        XCTAssertFalse(controller.data!.vendorLegitimateInterests.contains(3))
        _ = try controller.act(.objectAll, now: now, screen: 2, language: "en")
        XCTAssertTrue(controller.data!.purposeLegitimateInterests.isEmpty)
        let expired = now + Int64(config().lifetimeDays) * 86400000
        XCTAssertEqual(controller.refresh(config(), nil, now: expired, fetchedAt: nil, latest: 100).reason, "expired")
        XCTAssertFalse(store.keys.keys.contains("IABTCF_TCString"))
    }
    // android: lifecycleCleansForeignKeysAndKeepsOutOfScopePrivateRecord
    func testLifecycleCleansForeignKeysAndKeepsOutOfScopePrivateRecord() throws {
        let store = Store(); store.keys["IABTCF_PublisherConsent"] = .text("foreign"); store.keys["IABTCF_CmpSdkID"] = .integer(2)
        let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        XCTAssertFalse(store.keys.keys.contains("IABTCF_PublisherConsent"))
        _ = try controller.act(.acceptAll, now: now, screen: 1, language: "en")
        let tc = controller.data!.tcString
        let out = TcfConfig.parse(Fixtures.read("tcf/configs/not-applicable.json"))!
        XCTAssertEqual(controller.refresh(out, try gvl(), now: now, fetchedAt: now, latest: 100).status, .notApplicable)
        XCTAssertFalse(store.keys.keys.contains("IABTCF_TCString"))
        XCTAssertEqual(controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .current)
        XCTAssertEqual(controller.data!.tcString, tc)
    }
    // ios-only: Android's readPublic already maps wrong types to null (DefaultPrefsInAppKeyStore).
    func testWrongTypedOwnedValueIsRemovedAndNeverBlocksLifecycle() throws {
        // `nil` is how a platform store reports a Bool/array/Double under an owned key.
        for tv in [false, true] {
            let store = Store()
            store.keys["IABTCF_gdprApplies"] = .some(nil); store.keys["IABTCF_UnknownFutureKey"] = .some(nil)
            if tv { store.keys["IABGPP_2_TCString"] = .some(nil) }
            store.keys["app_unrelated"] = .text("keep")
            let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 }, tv: tv)
            let decision = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
            XCTAssertEqual(decision.status, .awaitingAction, "tv=\(tv)")
            XCTAssertNil(decision.reason)
            XCTAssertFalse(store.keys.values.contains { $0 == nil }, "tv=\(tv)")
            XCTAssertFalse(store.keys.keys.contains("IABTCF_UnknownFutureKey"))
            XCTAssertFalse(store.keys.keys.contains("IABGPP_2_TCString"))
            XCTAssertEqual(store.keys["IABTCF_gdprApplies"], .integer(1))
            XCTAssertEqual(store.keys["IABTCF_CmpSdkID"], .integer(4095))
            XCTAssertEqual(store.keys["app_unrelated"], .text("keep"))
            // An owned key we wrote that is later overwritten with a wrong type is rewritten.
            _ = try controller.act(.rejectAll, now: now, screen: 1, language: "en")
            store.keys["IABTCF_TCString"] = .some(nil)
            XCTAssertEqual(controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .current)
            XCTAssertEqual(store.keys["IABTCF_TCString"], .text(controller.data!.tcString!))
            // clear() recovers too: it reads the keys first and must not stop on an unreadable one.
            store.keys["IABTCF_PublisherCC"] = .some(nil)
            try controller.clear()
            XCTAssertEqual(store.keys.keys.sorted(), ["app_unrelated"], "tv=\(tv)")
        }
    }
    // Owner decision 2026-11-04 (option A), TCF on: clear() never removes another CMP's keys, even
    // after this SDK wrote keys of the same names. Only the private record goes. Android mirrors it.
    // android: clearKeepsAnotherCmpsKeysAndDropsOnlyOurPrivateRecord
    func testClearKeepsAnotherCmpsKeysAndDropsOnlyOurPrivateRecord() throws {
        let store = Store(); let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        _ = try controller.act(.acceptAll, now: now, screen: 1, language: "en")
        XCTAssertNotNil(controller.record)
        store.keys["IABTCF_CmpSdkID"] = .integer(300) // another CMP took over the store
        store.keys["IABTCF_TCString"] = .text("another CMP")
        let before = store.keys
        try controller.clear()
        XCTAssertEqual(store.keys, before)
        XCTAssertNil(controller.record)
        XCTAssertEqual(controller.decision.status, .dormant)
        let journal = try JSONDecoder().decode(TcfJournal.self, from: Data(XCTUnwrap(store.privateValue).utf8))
        XCTAssertNil(journal.record)
    }
    // android: clearRemovesEveryIabKeyWhenCmpSdkIdIsOurs
    func testClearRemovesEveryIabKeyWhenCmpSdkIdIsOurs() throws {
        let store = Store(); let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        _ = try controller.act(.acceptAll, now: now, screen: 1, language: "en")
        store.keys["IABTCF_UnknownFutureKey"] = .text("not journaled, but stamped with our ID")
        store.keys["app_unrelated"] = .text("keep")
        try controller.clear()
        XCTAssertEqual(store.keys.keys.sorted(), ["app_unrelated"])
    }
    // ios-only: stale-GVL withdrawal; the Android lane mirrors it separately.
    func testUserCanWithdrawWhenTheCachedGvlIsStaleAndOfflineButNeverGrant() throws {
        let day: Int64 = 86_400_000
        let store = Store(); let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        XCTAssertFalse(controller.withdrawalAvailable)
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        XCTAssertThrowsError(try controller.withdraw(now: now - 8 * day, screen: 2, language: "en")) // nothing stored yet
        _ = try controller.act(.acceptAll, now: now, screen: 1, language: "en")
        let accepted = try XCTUnwrap(controller.data)
        XCTAssertFalse(accepted.purposeConsents.isEmpty)
        // Over 7 days since the last GVL fetch, still offline: keys stay, choices cannot be shown.
        let stale = controller.refresh(config(), try gvl(), now: now, fetchedAt: now - 8 * day, latest: 100)
        XCTAssertEqual(stale.status, .notReady); XCTAssertNil(stale.reason)
        XCTAssertEqual(store.keys["IABTCF_TCString"], .text(accepted.tcString!))
        XCTAssertTrue(controller.withdrawalAvailable)
        XCTAssertThrowsError(try controller.act(.acceptAll, now: now, screen: 2, language: "en"))
        XCTAssertThrowsError(try controller.act(.save(.init(purposeConsents: [1]), atpConsents: []), now: now, screen: 2, language: "en"))
        let record = try XCTUnwrap(try controller.withdraw(now: now, screen: 2, language: "en", consentId: "id-1"))
        XCTAssertEqual(record.method, "withdraw_all"); XCTAssertEqual(record.consentId, "id-1"); XCTAssertEqual(record.grantedCategories, ["necessary"])
        let withdrawn = try Codec().decode(record.tcString).choices
        XCTAssertTrue(withdrawn.purposeConsents.isEmpty); XCTAssertTrue(withdrawn.vendorConsents.isEmpty); XCTAssertTrue(withdrawn.specialFeatureOptins.isEmpty)
        XCTAssertEqual(withdrawn.purposeLegitimateInterests, accepted.purposeLegitimateInterests)
        XCTAssertEqual(withdrawn.disclosedVendors, accepted.disclosedVendors)
        XCTAssertEqual(store.keys["IABTCF_TCString"], .text(record.tcString))
        XCTAssertEqual(controller.decision.status, .notReady, "withdrawal never makes a stale GVL current")
        XCTAssertNotNil(controller.pendingLogRecord, "the withdrawal is logged like any other action")
        XCTAssertThrowsError(try controller.act(.acceptAll, now: now, screen: 2, language: "en"))
        // Back online: the withdrawn record is the current one.
        XCTAssertEqual(controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .current)
        XCTAssertEqual(controller.data?.tcString, record.tcString)
        XCTAssertTrue(controller.data!.purposeConsents.isEmpty)
    }
    // ios-only: stale-GVL withdrawal without any cached GVL removes the consent signal.
    func testWithdrawalWithoutAnyCachedGvlRemovesTheConsentKeys() throws {
        let store = Store(); let controller = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        store.keys["app_unrelated"] = .text("keep")
        _ = controller.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100)
        _ = try controller.act(.acceptAll, now: now, screen: 1, language: "en")
        XCTAssertEqual(controller.refresh(config(), nil, now: now, fetchedAt: nil, latest: nil).status, .notReady)
        XCTAssertTrue(store.keys.keys.contains("IABTCF_TCString"))
        XCTAssertTrue(controller.withdrawalAvailable)
        XCTAssertNil(try controller.withdraw(now: now, screen: 2, language: "en"))
        XCTAssertEqual(Set(store.keys.keys), ["IABTCF_CmpSdkID", "IABTCF_CmpSdkVersion", "IABTCF_gdprApplies", "app_unrelated"])
        XCTAssertNil(controller.record); XCTAssertFalse(controller.withdrawalAvailable)
        XCTAssertEqual(controller.decision.status, .notReady)
        // A later restart reads the journal: the record stays gone.
        let restarted = TcfLifecycle(store, codec: Codec(), identity: { 4095 })
        XCTAssertEqual(restarted.refresh(config(), try gvl(), now: now, fetchedAt: now, latest: 100).status, .awaitingAction)
        XCTAssertFalse(store.keys.keys.contains("IABTCF_TCString"))
    }
}
