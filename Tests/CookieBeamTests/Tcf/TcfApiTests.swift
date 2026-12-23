import Foundation
import XCTest
@testable import CookieBeam
final class TcfApiTests: XCTestCase {
    private final class PipelineApi: ConsentApi, @unchecked Sendable {
        let body: String
        var logs: [ConsentLogRequest] = []
        init(_ body: String) { self.body = body }
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: body, etag: nil) }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult { .fetched(body: Fixtures.read("tcf/gvl/synthetic-v100.json"), etag: "gvl100") }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { logs.append(request); return .retryable(reason: "offline") }
    }
    // android: coreRefreshAndUiDecisionUsePendingLogWithoutCategorySynthesis
    func testCoreRefreshAndUiDecisionUsePendingLogWithoutCategorySynthesis() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        let config = try MobileConfig.parse(body); let api = PipelineApi(body)
        let storage = DurableTestStorage(); let platform = TcfLifecycleTests.Store()
        let options = CookieBeamOptions(publicBannerId: config.banner.publicId)
        let sdk = try CookieBeamConsent(options: options, storage: storage, api: api, tcf: .init(enabled: true), clock: { 1609459200000 })
        try sdk.installTcfBinding(TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api, persistence: platform, cacheDirectory: directory, clock: { 1609459200000 }, codec: TcfLifecycleTests.Codec(), identityResolver: { _ in 4095 }))
        _ = try await sdk.refresh()
        XCTAssertEqual(sdk.tcfStatus, .awaitingAction)
        let beforeCategoryActions = platform.keys
        _ = try await sdk.acceptAll()
        _ = try await sdk.rejectAll()
        let categorySave = try await sdk.save(["analytics": true])
        XCTAssertEqual(categorySave, sdk.storedState()) // web permits category-only state writes
        XCTAssertEqual(beforeCategoryActions, platform.keys)
        XCTAssertTrue(api.logs.isEmpty)
        XCTAssertNil(sdk.tcData?.tcString)
        XCTAssertEqual(try sdk.effectiveConsent().grantedCategories, ["necessary"])
        let beforeUnsupported = platform.keys
        storage.supportsDurableWrites = false
        do {
            try await sdk.commitTcfAction(.rejectAll, screen: 1)
            XCTFail("unsupported storage must refuse TCF")
        } catch ConsentStorageDurabilityError.unsupported {}
        XCTAssertEqual(beforeUnsupported, platform.keys)
        XCTAssertTrue(api.logs.isEmpty)
        storage.supportsDurableWrites = true
        storage.fail = true
        do {
            try await sdk.commitTcfAction(.rejectAll, screen: 1)
            XCTFail("audit write failure must propagate")
        } catch ConsentStorageDurabilityError.writeFailed {}
        XCTAssertTrue(api.logs.isEmpty)
        XCTAssertFalse(storage.snapshot().keys.contains { $0.hasSuffix("pending-log") })
        storage.fail = false
        _ = try await sdk.refresh() // retry pending journal audit after durable storage recovers
        XCTAssertEqual(sdk.tcfStatus, .current)
        XCTAssertEqual(sdk.tcData?.tcString, api.logs.last?.tcf?.tcString)
        XCTAssertEqual(config.environment.slug, api.logs.last?.tcf?.environment)
        let pending = try XCTUnwrap(storage.snapshot().first { $0.key.hasSuffix("pending-log") }?.value)
        XCTAssertTrue(pending.contains("tcString"))
        let count = api.logs.count
        _ = await sdk.flushPendingLog()
        XCTAssertEqual(api.logs.count, count + 1)
        XCTAssertEqual(api.logs[api.logs.count - 2], api.logs.last)
        let tc = sdk.tcData
        let publicKeys = platform.keys
        let privateJournal = platform.privateValue
        let pendingBeforeCategory = storage.snapshot().first { $0.key.hasSuffix("pending-log") }?.value
        for status in [TcfStatus.current, .notReady] {
            sdk.applyTcfState(status, data: status == .current ? tc : nil)
            _ = try await sdk.acceptAll()
            _ = try await sdk.rejectAll()
            _ = try await sdk.save(["analytics": true])
            XCTAssertEqual(sdk.tcfStatus, status)
            XCTAssertEqual(sdk.tcData, status == .current ? tc : nil)
            XCTAssertEqual(platform.keys, publicKeys)
            XCTAssertEqual(platform.privateValue, privateJournal)
            XCTAssertEqual(storage.snapshot().first { $0.key.hasSuffix("pending-log") }?.value, pendingBeforeCategory)
            XCTAssertTrue(api.logs.allSatisfy { $0.tcf?.tcString == tc?.tcString })
        }

    }

    private final class KeyRecordingApi: ConsentApi, @unchecked Sendable {
        let body: String
        var sent: [(key: String, request: ConsentLogRequest)] = []
        init(_ body: String) { self.body = body }
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: body, etag: nil) }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult { .fetched(body: Fixtures.read("tcf/gvl/synthetic-v100.json"), etag: "gvl100") }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
        func logConsent(_ request: ConsentLogRequest, idempotencyKey: String) async -> ConsentLogResult {
            sent.append((idempotencyKey, request)); return .retryable(reason: "offline")
        }
    }

    /// Like `TcfLifecycleTests.Codec`, but the same choices always give the same string (sorted
    /// keys and ids), as the real encoder does; `JSONEncoder` writes a `Set` in hash order.
    private struct CanonicalCodec: TcfCodec {
        func encode(_ input: TcfEncodingInput) throws -> TcfDecoded {
            let c = input.choices
            let fields: [String: [Int]] = [
                "purposeConsents": c.purposeConsents.sorted(), "purposeLegitimateInterests": c.purposeLegitimateInterests.sorted(),
                "vendorConsents": c.vendorConsents.sorted(), "vendorLegitimateInterests": c.vendorLegitimateInterests.sorted(),
                "specialFeatureOptins": c.specialFeatureOptins.sorted(), "disclosedVendors": c.disclosedVendors.sorted(),
            ]
            let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
            let day = input.now / 86400000 * 86400000
            let tc = try encoder.encode(fields).base64EncodedString() + (day == 1609459200000 ? "" : ".\(day)")
            return .init(tcString: tc, cmpId: 4095, dayMs: day, policy: input.gvl.policy, choices: c)
        }
        func decode(_ tc: String) throws -> TcfDecoded { try TcfLifecycleTests.Codec().decode(tc) }
        func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] {
            try TcfLifecycleTests.Codec().keys(decoded, config: config, gvl: gvl, tv: tv, ac: ac)
        }
    }

    // Train #36 worker review: the server scopes Idempotency-Key per API key, which every install of
    // an app shares, and answers a reused key with a different body with 422 (lib/api/idempotency.ts),
    // which the queue drops. Two installs making the same TCF choice in the same millisecond encode
    // the same TC string, so a key of (tcString, decidedAt) alone collided and the second install's
    // consent log was lost. Each install's key must differ; one install's resend must keep its key.
    // android: twoInstallsWithTheSameTcfChoiceInTheSameMillisecondSendDifferentIdempotencyKeys
    func testTwoInstallsWithTheSameTcfChoiceInTheSameMillisecondSendDifferentIdempotencyKeys() async throws {
        let body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        let config = try MobileConfig.parse(body)
        let options = CookieBeamOptions(publicBannerId: config.banner.publicId)
        func install() async throws -> KeyRecordingApi {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let api = KeyRecordingApi(body)
            let sdk = try CookieBeamConsent(options: options, storage: DurableTestStorage(), api: api, tcf: .init(enabled: true), clock: { 1609459200000 })
            try sdk.installTcfBinding(TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api, persistence: TcfLifecycleTests.Store(), cacheDirectory: directory, clock: { 1609459200000 }, codec: CanonicalCodec(), identityResolver: { _ in 4095 }))
            _ = try await sdk.refresh()
            try await sdk.commitTcfAction(.rejectAll, screen: 1)
            _ = await sdk.flushPendingLog()
            return api
        }
        let first = try await install(), second = try await install()
        let a = try XCTUnwrap(first.sent.first), b = try XCTUnwrap(second.sent.first)
        XCTAssertEqual(a.request.tcf?.tcString, b.request.tcf?.tcString, "precondition: the same choice at the same time encodes the same TC string")
        XCTAssertNotEqual(a.request.consentId, b.request.consentId, "precondition: two installs")
        XCTAssertNotEqual(a.key, b.key, "two installs must never share an idempotency key")
        XCTAssertGreaterThanOrEqual(first.sent.count, 2, "the flush resends the queued log")
        XCTAssertEqual(Set(first.sent.map(\.key)).count, 1, "a resend of one install's log keeps its key")
    }

    private final class Api: ConsentApi, @unchecked Sendable {
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: Fixtures.deJson, etag: nil) }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    // android: dormantApiDoesNotMutateStorage
    func testDormantApiDoesNotMutateStorage() throws {
        let storage = InMemoryConsentStorage()
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: storage, api: Api(), tcf: .init(enabled: true))
        XCTAssertEqual(sdk.tcfStatus, .dormant)
        XCTAssertNil(sdk.tcData)
        try sdk.clearTcfKeys()
        XCTAssertTrue(storage.snapshot().isEmpty)
    }
    // ios-only: Android's facade refuses to install a platform with TCF off; tracked for the Android lane.
    func testClearTcfKeysClearsOwnedKeysWhenTcfIsOff() throws {
        for tv in [false, true] {
            for sdk in [CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(), api: Api()),
                        try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(), api: Api(), tcf: .init(enabled: false))] {
                let store = TcfLifecycleTests.Store()
                store.privateValue = #"{"generation":3,"keysCommittedGeneration":3,"schema":1,"writtenKeys":["IABTCF_TCString"]}"#
                // Stamped with our validation CMP ID, so every IAB key is ours (TcfClearRule).
                let seeded: [String: TcfValue?] = ["IABTCF_TCString": .text("left-behind"), "IABTCF_CmpSdkID": .integer(CmpIdentity.VALIDATION_CMP_ID),
                                                   "IABTCF_gdprApplies": TcfValue?.none, "app_unrelated": .text("keep")]
                store.keys = seeded
                if tv { store.keys["IABGPP_2_TCString"] = .text("left-behind") }
                let before = store.keys
                try sdk.installTcfPlatform(persistence: store, cacheDirectory: FileManager.default.temporaryDirectory, tv: tv)
                XCTAssertEqual(store.keys, before, "installing with TCF off never clears")
                XCTAssertEqual(store.writes, 0)
                XCTAssertEqual(sdk.tcfStatus, .dormant)
                try sdk.clearTcfKeys()
                XCTAssertEqual(store.keys, ["app_unrelated": .some(.text("keep"))], "tv=\(tv)")
                let journal = try JSONDecoder().decode(TcfJournal.self, from: Data(XCTUnwrap(store.privateValue).utf8))
                XCTAssertNil(journal.record); XCTAssertTrue(journal.writtenKeys.isEmpty)
                XCTAssertEqual(journal.generation, 4); XCTAssertEqual(journal.keysCommittedGeneration, 4)
                XCTAssertEqual(sdk.tcfStatus, .dormant)
            }
        }
    }
    // Owner decision 2026-11-04 (option A): IABTCF_CmpSdkID names another CMP, so no public key is
    // removed, not even one our journal once wrote. Only the private journal record is dropped.
    // ios-only: mirrors Android tcf/TcfReviewFixesTest.clearKeepsEveryPublicKeyWhenCmpSdkIdIsAnotherCmpsEvenIfJournaled (that class is not paired yet, #2991)
    func testClearTcfKeysWithTcfOffKeepsAnotherCmpsKeys() throws {
        for tv in [false, true] {
            let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(), api: Api(), tcf: .init(enabled: false))
            let store = TcfLifecycleTests.Store()
            store.privateValue = #"{"generation":3,"keysCommittedGeneration":3,"schema":1,"writtenKeys":["IABTCF_TCString","IABTCF_CmpSdkID"]}"#
            store.keys = ["IABTCF_TCString": .text("another CMP"), "IABTCF_CmpSdkID": .integer(300),
                          "IABTCF_gdprApplies": .integer(1), "app_unrelated": .text("keep")]
            if tv { store.keys["IABGPP_2_TCString"] = .text("another CMP") }
            let before = store.keys
            try sdk.installTcfPlatform(persistence: store, cacheDirectory: FileManager.default.temporaryDirectory, tv: tv)
            try sdk.clearTcfKeys()
            XCTAssertEqual(store.keys, before, "tv=\(tv)")
            let journal = try JSONDecoder().decode(TcfJournal.self, from: Data(XCTUnwrap(store.privateValue).utf8))
            XCTAssertNil(journal.record); XCTAssertTrue(journal.writtenKeys.isEmpty)
            XCTAssertEqual(sdk.tcfStatus, .dormant)
        }
    }
    // ios-only: mirrors Android tcf/TcfReviewFixesTest.clearRemovesOnlyJournaledKeysWhenCmpSdkIdIsAbsent (that class is not paired yet, #2991)
    func testClearTcfKeysWithTcfOffAndNoCmpSdkIdRemovesOnlyJournaledKeys() throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(), api: Api(), tcf: .init(enabled: false))
        let store = TcfLifecycleTests.Store()
        store.privateValue = #"{"generation":3,"keysCommittedGeneration":3,"schema":1,"writtenKeys":["IABTCF_TCString"]}"#
        store.keys = ["IABTCF_TCString": .text("left-behind"), "IABTCF_PublisherCC": .text("DE"), "app_unrelated": .text("keep")]
        try sdk.installTcfPlatform(persistence: store, cacheDirectory: FileManager.default.temporaryDirectory)
        try sdk.clearTcfKeys()
        XCTAssertEqual(store.keys, ["IABTCF_PublisherCC": .some(.text("DE")), "app_unrelated": .some(.text("keep"))])
    }
    private final class OfflineAfterFirstGvl: ConsentApi, @unchecked Sendable {
        let body: String; var online = true; var logs: [ConsentLogRequest] = []
        init(_ body: String) { self.body = body }
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            if online { return .fetched(body: body, etag: nil) }; throw URLError(.notConnectedToInternet)
        }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult {
            if online { return .fetched(body: Fixtures.read("tcf/gvl/synthetic-v100.json"), etag: "gvl100") }; throw URLError(.notConnectedToInternet)
        }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { logs.append(request); return online ? .logged() : .retryable(reason: "offline") }
    }
    // ios-only: stale-GVL withdrawal through the facade; the Android lane mirrors it separately.
    func testUserCanWithdrawThroughTheFacadeWhenTheGvlIsStaleAndOffline() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        let config = try MobileConfig.parse(body); let api = OfflineAfterFirstGvl(body)
        let storage = DurableTestStorage(); let platform = TcfLifecycleTests.Store()
        let options = CookieBeamOptions(publicBannerId: config.banner.publicId)
        final class Clock: @unchecked Sendable { var now: Int64 = 1609459200000 }
        let clock = Clock()
        let sdk = try CookieBeamConsent(options: options, storage: storage, api: api, tcf: .init(enabled: true), clock: { clock.now })
        try sdk.installTcfBinding(TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api, persistence: platform, cacheDirectory: directory, clock: { clock.now }, codec: TcfLifecycleTests.Codec(), identityResolver: { _ in 4095 }))
        _ = try await sdk.refresh()
        XCTAssertFalse(sdk.tcfWithdrawalOnlyAvailable, "nothing stored")
        try await sdk.commitTcfAction(.acceptAll, screen: 1)
        XCTAssertEqual(sdk.tcfStatus, .current)
        XCTAssertFalse(sdk.tcfWithdrawalOnlyAvailable, "the full layer is available")
        let accepted = try XCTUnwrap(platform.keys["IABTCF_TCString"] ?? nil)
        api.online = false; clock.now += 8 * 86_400_000
        _ = try? await sdk.refresh()
        XCTAssertEqual(sdk.tcfStatus, .notReady)
        XCTAssertNil(sdk.tcfPresentationSnapshot(), "a stale GVL cannot be shown")
        XCTAssertEqual(platform.keys["IABTCF_TCString"], accepted, "transient not-ready keeps the keys")
        XCTAssertTrue(sdk.tcfWithdrawalOnlyAvailable)
        do { try await sdk.commitTcfAction(.acceptAll, screen: 2); XCTFail("a stale GVL must never grant") } catch {}
        try await sdk.withdrawTcfConsent()
        guard case let .text(tc)? = platform.keys["IABTCF_TCString"] ?? nil else { return XCTFail("withdrawn TC string missing") }
        XCTAssertNotEqual(.text(tc), accepted)
        let choices = try TcfLifecycleTests.Codec().decode(tc).choices
        XCTAssertTrue(choices.purposeConsents.isEmpty); XCTAssertTrue(choices.vendorConsents.isEmpty); XCTAssertTrue(choices.specialFeatureOptins.isEmpty)
        XCTAssertEqual(sdk.tcfStatus, .notReady)
        XCTAssertEqual(try sdk.effectiveConsent().grantedCategories, ["necessary"])
        // Offline, the withdrawal stays queued for the log (#2991).
        XCTAssertTrue(storage.get(StorageKeys(publicBannerId: options.publicBannerId, environment: options.environment).pendingLog)?.contains(tc) == true, "the withdrawal is queued for the log")
        // Back online the withdrawn record is current, and the full layer returns.
        api.online = true
        _ = try await sdk.refresh()
        XCTAssertEqual(api.logs.last?.tcf?.tcString, tc, "the withdrawal is logged")
        XCTAssertEqual(api.logs.last?.method, "accept_necessary")
        XCTAssertEqual(sdk.tcfStatus, .current)
        XCTAssertEqual(sdk.tcData?.tcString, tc)
        XCTAssertFalse(sdk.tcfWithdrawalOnlyAvailable)
    }
}
