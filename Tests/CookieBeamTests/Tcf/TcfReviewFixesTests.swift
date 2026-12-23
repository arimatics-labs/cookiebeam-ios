import Foundation
import XCTest
@testable import CookieBeam

/// Mirrors `TcfReviewFixesTest.kt` (Android): regression tests for the native stack review of
/// 2026-11-04 (#2991). Where iOS deliberately differs (withdrawal re-encodes a withdrawn TC string
/// from the cached GVL instead of removing the signal, see `TcfLifecycle.withdraw`), the mirror
/// checks the shared property and says what differs.
final class TcfReviewFixesTests: XCTestCase {
    /// Opens once; every waiter (and any later one) then continues.
    final class Gate: @unchecked Sendable {
        private let lock = NSLock(); private var open = false; private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.lock()
                if open { lock.unlock(); continuation.resume() } else { waiters.append(continuation); lock.unlock() }
            }
        }
        func release() { lock.lock(); open = true; let pending = waiters; waiters = []; lock.unlock(); pending.forEach { $0.resume() } }
    }
    final class Flag: @unchecked Sendable {
        private let lock = NSLock(); private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }

    /// A transport whose GVL fetch can be held open, like a 10 s connect + 10 s read.
    final class GatedFixture: ConsentApi, @unchecked Sendable {
        var now: Int64 = 1609459200000
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("cb-review-" + UUID().uuidString)
        let store = TcfLifecycleTests.Store()
        var gvlBody = Fixtures.edit(Fixtures.read("tcf/gvl/synthetic-v100.json"), ["language": "en"])
        var gate: Gate?
        var offline = false
        let entered = Flag()
        let body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        lazy var options = CookieBeamOptions(publicBannerId: try! MobileConfig.parse(body).banner.publicId)
        lazy var binding = makeBinding(store)

        func makeBinding(_ persistence: TcfPersistence) -> TcfBinding {
            TcfBinding(options: options, tcfOptions: .init(enabled: true), api: self, persistence: persistence, cacheDirectory: directory,
                       clock: { [unowned self] in self.now }, codec: TcfLifecycleTests.Codec(), identityResolver: { _ in 4095 })
        }
        func configure(_ target: TcfBinding? = nil) throws { try (target ?? binding).configure(MobileConfig.parse(body), body: body) }

        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            .fetched(body: body, etag: nil)
        }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult {
            entered.set()
            if let gate { await gate.wait() }
            if offline { throw URLError(.notConnectedToInternet) }
            return .fetched(body: gvlBody, etag: nil)
        }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
        deinit { gate?.release(); try? FileManager.default.removeItem(at: directory) }
    }

    private func fixture() throws -> GatedFixture { let f = GatedFixture(); try f.configure(); return f }
    struct Blocked: Error {}
    final class ResultBox<T>: @unchecked Sendable { let lock = NSLock(); var result: Result<T, Error>? }
    /// Runs `block` on its own thread and fails unless it returns within two seconds.
    private func promptly<T>(_ block: @escaping () throws -> T) async throws -> T {
        let box = ResultBox<T>()
        Thread { let result = Result { try block() }; box.lock.lock(); box.result = result; box.lock.unlock() }.start()
        for _ in 0..<200 {
            box.lock.lock(); let result = box.result; box.lock.unlock()
            if let result { return try result.get() }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("blocked for over two seconds"); throw Blocked()
    }
    private func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<200 { if condition() { return true }; try await Task.sleep(nanoseconds: 10_000_000) }
        return condition()
    }
    private func choices(_ value: TcfValue??) throws -> TcfChoices {
        guard case let .text(tc)?? = value else { throw Blocked() }
        return try TcfLifecycleTests.Codec().decode(tc).choices
    }

    // android: refreshDoesNotHoldTheLockDuringTheGvlFetch
    func testRefreshDoesNotHoldTheLockDuringTheGvlFetch() async throws {
        let f = try fixture()
        await f.binding.refresh()
        let shown = try XCTUnwrap(f.binding.presentationSnapshot())
        let gate = Gate(); f.gate = gate
        let refreshing = Task { await f.binding.refresh() }
        let started = try await eventually { f.entered.isSet }
        XCTAssertTrue(started, "fetch did not start")
        let binding = f.binding
        let revision = try await promptly { binding.presentationSnapshot()?.revision }
        XCTAssertEqual(revision, shown.revision)
        // Other locked operations are not blocked by the network either.
        _ = try await promptly { binding.decision }
        try await promptly { try f.configure() }
        gate.release()
        await refreshing.value
        XCTAssertEqual(f.binding.decision.status, .awaitingAction)
    }

    // android: anOpenPresentationNeverDisappearsWhileConfigureRuns
    func testAnOpenPresentationNeverDisappearsWhileConfigureRuns() async throws {
        final class Gated: TcfPersistence, @unchecked Sendable {
            let inner: TcfLifecycleTests.Store; let hold = Flag(); let inside = Flag(); let release = DispatchSemaphore(value: 0)
            var holding = false
            init(_ inner: TcfLifecycleTests.Store) { self.inner = inner }
            func readPrivate() -> TcfPrivateRead {
                if holding { holding = false; inside.set(); _ = release.wait(timeout: .now() + 10) }
                return inner.readPrivate()
            }
            func writePrivate(_ value: String) throws { try inner.writePrivate(value) }
            func readPublic() throws -> [String: TcfValue?] { try inner.readPublic() }
            func commitPublic(_ plan: KeyWritePlan) throws { try inner.commitPublic(plan) }
        }
        let f = GatedFixture()
        let gated = Gated(f.store)
        let binding = f.makeBinding(gated)
        try f.configure(binding); await binding.refresh()
        let shown = try XCTUnwrap(binding.presentationSnapshot())
        gated.holding = true
        let done = Flag()
        Thread { try? f.configure(binding); done.set() }.start()
        let reached = try await eventually { gated.inside.isSet }
        XCTAssertTrue(reached, "configure did not reach the store")
        // Before the fix configure took a fresh random revision and readers waited on the binding lock.
        let revision = try await promptly { binding.presentationSnapshot()?.revision }
        XCTAssertEqual(revision, shown.revision)
        gated.release.signal()
        let finished = try await eventually { done.isSet }
        XCTAssertTrue(finished)
        XCTAssertEqual(binding.presentationSnapshot()?.revision, shown.revision)
    }

    // android: aFetchStartedBeforeSuspendNeverLands
    func testAFetchStartedBeforeSuspendNeverLands() async throws {
        let f = try fixture()
        let gate = Gate(); f.gate = gate
        let refreshing = Task { await f.binding.refresh() }
        let started = try await eventually { f.entered.isSet }
        XCTAssertTrue(started)
        let binding = f.binding
        try await promptly { binding.suspend() }
        gate.release()
        await refreshing.value
        XCTAssertEqual(f.binding.decision.status, .notReady)
        XCTAssertNil(f.binding.presentationSnapshot())
        try f.configure()
        // The stale response was neither applied nor cached.
        XCTAssertNil(f.binding.presentationSnapshot())
        f.gate = nil
        await f.binding.refresh()
        XCTAssertNotNil(f.binding.presentationSnapshot())
    }

    // android: backToBackConfigureAndRefreshKeepTheDisplayedRevisionCommittable
    func testBackToBackConfigureAndRefreshKeepTheDisplayedRevisionCommittable() async throws {
        let f = try fixture()
        await f.binding.refresh()
        let shown = try XCTUnwrap(f.binding.presentationSnapshot())
        // The sample's back-to-back calls and a refresh on foreground: identical content.
        try f.configure(); await f.binding.refresh(); try f.configure(); await f.binding.refresh()
        XCTAssertEqual(f.binding.presentationSnapshot()?.revision, shown.revision)
        let record = try f.binding.act(.acceptAll, screen: 1, language: "en", expectedRevision: shown.revision)
        XCTAssertEqual(record.method, "accept_all")
    }

    // android: changedContentIsATypedStaleFailureThatWritesNothing
    func testChangedContentIsATypedStaleFailureThatWritesNothing() async throws {
        let f = try fixture()
        await f.binding.refresh()
        let shown = try XCTUnwrap(f.binding.presentationSnapshot())
        f.gvlBody = Fixtures.edit(f.gvlBody, ["vendors.1.name": "Renamed partner"])
        await f.binding.refresh()
        let current = try XCTUnwrap(f.binding.presentationSnapshot())
        XCTAssertNotEqual(shown.revision, current.revision)
        let keys = f.store.keys
        XCTAssertThrowsError(try f.binding.act(.acceptAll, screen: 1, language: "en", expectedRevision: shown.revision)) { error in
            guard case TcfLifecycle.Failure.stalePresentation = error else { return XCTFail("expected stalePresentation, got \(error)") }
        }
        XCTAssertEqual(f.store.keys, keys)
        XCTAssertNoThrow(try f.binding.act(.rejectAll, screen: 1, language: "en", expectedRevision: current.revision))
    }

    // iOS keeps the withdrawn record (re-encoded from the cached GVL, no consent bit left) where
    // Android removes the signal, so back online the withdrawn record is current rather than asked
    // again; either way no consent survives and nothing grants.
    // android: withdrawalStaysPossibleOfflineWithAGvlOverAWeekOld
    func testWithdrawalStaysPossibleOfflineWithAGvlOverAWeekOld() async throws {
        let f = try fixture()
        await f.binding.refresh()
        let shown = try XCTUnwrap(f.binding.presentationSnapshot())
        XCTAssertFalse(f.binding.withdrawalOnlyAvailable(), "only offered when choices cannot be presented")
        _ = try f.binding.act(.acceptAll, screen: 1, language: "en", expectedRevision: shown.revision)
        XCTAssertEqual(f.binding.decision.status, .current)
        XCTAssertFalse(try choices(f.store.keys["IABTCF_TCString"]).purposeConsents.isEmpty)
        f.now += 8 * 86400000
        f.offline = true
        try f.configure(); await f.binding.refresh()
        XCTAssertEqual(f.binding.decision.status, .notReady)
        XCTAssertNotNil(f.store.keys["IABTCF_TCString"] ?? nil, "an offline launch keeps the stored signal")
        XCTAssertNil(f.binding.presentationSnapshot())
        XCTAssertTrue(f.binding.withdrawalOnlyAvailable())
        let record = try XCTUnwrap(try f.binding.withdraw(screen: 2))
        XCTAssertEqual(record.method, "withdraw_all")
        let left = try choices(f.store.keys["IABTCF_TCString"])
        XCTAssertTrue(left.purposeConsents.isEmpty && left.vendorConsents.isEmpty && left.specialFeatureOptins.isEmpty, "no consent bits remain")
        XCTAssertEqual(f.store.keys["IABTCF_CmpSdkID"], .integer(4095))
        XCTAssertTrue(f.binding.data?.purposeConsents.isEmpty ?? true)
        // Back online the withdrawn record is the current one: still no consent, and the layer returns.
        f.offline = false
        await f.binding.refresh()
        XCTAssertEqual(f.binding.decision.status, .current)
        XCTAssertEqual(f.binding.data?.purposeConsents, [])
        XCTAssertNotNil(f.binding.presentationSnapshot())
    }

    /// The list ages past seven days with no mutation since (no refresh, no configure): the layer
    /// goes away by the clock alone, and withdrawal must be offered without waiting for a refresh.
    // android: withdrawalIsOfferedWhenTheListAgesOutWithoutARefresh
    func testWithdrawalIsOfferedWhenTheListAgesOutWithoutARefresh() async throws {
        let f = try fixture()
        await f.binding.refresh()
        let shown = try XCTUnwrap(f.binding.presentationSnapshot())
        _ = try f.binding.act(.acceptAll, screen: 1, language: "en", expectedRevision: shown.revision)
        XCTAssertEqual(f.binding.decision.status, .current)
        XCTAssertFalse(f.binding.withdrawalOnlyAvailable())
        f.now += 8 * 86400000
        XCTAssertNil(f.binding.presentationSnapshot())
        XCTAssertTrue(f.binding.withdrawalOnlyAvailable())
        let record = try XCTUnwrap(try f.binding.withdraw(screen: 2))
        XCTAssertEqual(record.method, "withdraw_all")
        let left = try choices(f.store.keys["IABTCF_TCString"])
        XCTAssertTrue(left.purposeConsents.isEmpty && left.vendorConsents.isEmpty && left.specialFeatureOptins.isEmpty)
        XCTAssertEqual(f.binding.decision.status, .notReady, "withdrawal never makes a stale list current")
    }

    // Android refuses its separate offline path while choices are presentable. iOS has one
    // withdrawal entry point: with a presentable layer it is the ordinary withdraw-all action
    // (a fresh record, status current), never the stale-list path.
    // android: offlineWithdrawalIsRefusedWhenChoicesArePresentable
    func testOfflineWithdrawalIsRefusedWhenChoicesArePresentable() async throws {
        let f = try fixture()
        await f.binding.refresh()
        _ = try f.binding.act(.acceptAll, screen: 1, language: "en")
        XCTAssertFalse(f.binding.withdrawalOnlyAvailable())
        let record = try XCTUnwrap(try f.binding.withdraw(screen: 2))
        XCTAssertEqual(record.method, "withdraw_all")
        XCTAssertEqual(f.binding.decision.status, .current)
        XCTAssertNotNil(f.binding.presentationSnapshot())
    }

    // On iOS the keys come from the bundled engine, which writes IABTCF_CmpSdkVersion from the
    // current identity (lib/cookiebeam-tcf/src/in-app/keys.ts, pinned by its keys.test.ts). This
    // checks the lifecycle side: a key left by an older version is rewritten on the next launch
    // and the stored decision itself is unchanged.
    // android: cmpSdkVersionIsTheCurrentSdkNotTheOneThatEncodedTheStoredString
    func testCmpSdkVersionIsTheCurrentSdkNotTheOneThatEncodedTheStoredString() throws {
        final class CurrentVersionCodec: TcfCodec {
            let inner = TcfLifecycleTests.Codec()
            func encode(_ input: TcfEncodingInput) throws -> TcfDecoded { try inner.encode(input) }
            func decode(_ tc: String) throws -> TcfDecoded { try inner.decode(tc) }
            func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] {
                var keys = try inner.keys(decoded, config: config, gvl: gvl, tv: tv, ac: ac)
                keys["IABTCF_CmpSdkVersion"] = .integer(CmpIdentity.COOKIEBEAM_CMP_VERSION)
                return keys
            }
        }
        let store = TcfLifecycleTests.Store(); let now: Int64 = 1609459200000
        let config = try XCTUnwrap(TcfConfig.parse(Fixtures.read("tcf/configs/validation-staging.json")))
        let gvl = try Gvl.parse(Fixtures.read("tcf/gvl/synthetic-v100.json"))
        let first = TcfLifecycle(store, codec: CurrentVersionCodec(), identity: { 4095 })
        _ = first.refresh(config, gvl, now: now, fetchedAt: now, latest: 100)
        _ = try first.act(.acceptAll, now: now, screen: 1, language: "en")
        let stored = store.keys["IABTCF_TCString"]
        // Simulate keys written by an older CMP version.
        store.keys["IABTCF_CmpSdkVersion"] = .integer(CmpIdentity.COOKIEBEAM_CMP_VERSION + 2)
        let upgraded = TcfLifecycle(store, codec: CurrentVersionCodec(), identity: { 4095 })
        XCTAssertEqual(upgraded.refresh(config, gvl, now: now, fetchedAt: now, latest: 100).status, .current)
        XCTAssertEqual(store.keys["IABTCF_CmpSdkVersion"], .integer(CmpIdentity.COOKIEBEAM_CMP_VERSION))
        XCTAssertEqual(store.keys["IABTCF_TCString"], stored, "the stored decision itself is unchanged")
    }

    // ---- clearTcfKeys while TCF is off ----

    private final class OffApi: ConsentApi, @unchecked Sendable {
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            .fetched(body: Fixtures.deJson, etag: nil)
        }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    private let journal = #"{"schema":1,"writtenKeys":["IABTCF_CmpSdkID","IABTCF_TCString","IABTCF_gdprApplies"],"generation":2,"keysCommittedGeneration":2}"#
    private func offSdk(_ platform: TcfLifecycleTests.Store) throws -> CookieBeamConsent {
        let sdk = CookieBeamConsent(options: CookieBeamOptions(publicBannerId: "banner"), storage: DurableTestStorage(), api: OffApi())
        try sdk.installTcfPlatform(persistence: platform, cacheDirectory: FileManager.default.temporaryDirectory)
        return sdk
    }
    /// The private journal left after a clear holds no record and claims no key.
    private func assertJournalEmptied(_ platform: TcfLifecycleTests.Store, file: StaticString = #filePath, line: UInt = #line) throws {
        guard let text = platform.privateValue else { return }
        let left = try JSONDecoder().decode(TcfJournal.self, from: Data(text.utf8))
        XCTAssertNil(left.record, file: file, line: line)
        XCTAssertTrue(left.writtenKeys.isEmpty, file: file, line: line)
    }

    // Owner decision 2026-11-04 (option A): IABTCF_CmpSdkID now names another CMP (77), so the
    // keys belong to that CMP even where our journal once wrote the same names. No public key is
    // removed; only our private record goes. (iOS keeps the journal file, emptied, with its
    // generation, instead of deleting it.)
    // android: clearKeepsEveryPublicKeyWhenCmpSdkIdIsAnotherCmpsEvenIfJournaled
    func testClearKeepsEveryPublicKeyWhenCmpSdkIdIsAnotherCmpsEvenIfJournaled() throws {
        let platform = TcfLifecycleTests.Store()
        platform.privateValue = journal
        platform.keys = ["IABTCF_CmpSdkID": .integer(77), "IABTCF_TCString": .text("from-an-earlier-release"),
                         "IABTCF_gdprApplies": .integer(1), "IABTCF_PublisherCC": .text("DE")]
        let before = platform.keys
        let sdk = try offSdk(platform)
        XCTAssertEqual(sdk.tcfStatus, .dormant)
        try sdk.clearTcfKeys()
        XCTAssertEqual(platform.keys, before)
        try assertJournalEmptied(platform)
    }

    // android: clearRemovesOnlyJournaledKeysWhenCmpSdkIdIsAbsent
    func testClearRemovesOnlyJournaledKeysWhenCmpSdkIdIsAbsent() throws {
        let platform = TcfLifecycleTests.Store()
        platform.privateValue = journal
        platform.keys = ["IABTCF_TCString": .text("from-an-earlier-release"), "IABTCF_gdprApplies": .integer(1),
                         "IABTCF_PublisherCC": .text("DE")] // PublisherCC is not journaled: not ours
        let sdk = try offSdk(platform)
        try sdk.clearTcfKeys()
        XCTAssertEqual(Set(platform.keys.keys), ["IABTCF_PublisherCC"])
        try assertJournalEmptied(platform)
    }

    // android: clearRemovesKeysStampedWithOurCmpIdAndKeepsAnotherCmps
    func testClearRemovesKeysStampedWithOurCmpIdAndKeepsAnotherCmps() throws {
        let ours = TcfLifecycleTests.Store()
        ours.keys = ["IABTCF_CmpSdkID": .integer(CmpIdentity.VALIDATION_CMP_ID), "IABTCF_TCString": .text("ours")]
        try offSdk(ours).clearTcfKeys()
        XCTAssertTrue(ours.keys.isEmpty)
        let foreign = TcfLifecycleTests.Store()
        foreign.keys = ["IABTCF_CmpSdkID": .integer(300), "IABTCF_TCString": .text("another CMP")]
        let before = foreign.keys
        try offSdk(foreign).clearTcfKeys()
        XCTAssertEqual(foreign.keys, before)
    }

    // Lock order: the binding lock may take the consent lock (drainPendingLog enqueues a log),
    // so clearTcfKeys must run the key removal with the consent lock released.
    // android: clearRunsTheKeyRemovalWithTheConsentLockReleased
    func testClearRunsTheKeyRemovalWithTheConsentLockReleased() throws {
        let sdk = CookieBeamConsent(options: CookieBeamOptions(publicBannerId: "banner"), storage: DurableTestStorage(), api: OffApi())
        let otherFinished = Flag()
        sdk.removeTcfKeys = {
            let finished = DispatchSemaphore(value: 0)
            Thread { sdk.reset(); finished.signal() }.start()
            if finished.wait(timeout: .now() + 5) == .success { otherFinished.set() }
        }
        try sdk.clearTcfKeys()
        XCTAssertTrue(otherFinished.isSet, "a consent-lock call blocked while clearTcfKeys removed keys")
        XCTAssertEqual(sdk.tcfStatus, .dormant)
    }
}
