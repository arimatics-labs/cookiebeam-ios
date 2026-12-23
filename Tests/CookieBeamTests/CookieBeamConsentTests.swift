import XCTest
@testable import CookieBeam

/// Mirrors `CookieBeamConsentTest.kt` (Android). Each test names its Android counterpart.
final class CookieBeamConsentTests: XCTestCase {
    private final class FakeApi: ConsentApi, @unchecked Sendable {
        var configBody: String = Fixtures.deJson
        var etag: String? = "\"v1\""
        var failFetch = false
        var notFound = false
        var fetches: [String?] = []
        var logs: [ConsentLogRequest] = []
        var logResult: ConsentLogResult = .logged()

        struct Offline: Error {}

        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            fetches.append(etag)
            if failFetch { throw Offline() }
            if notFound { return .notFound }
            if let etag = etag, etag == self.etag { return .notModified }
            return .fetched(body: configBody, etag: self.etag)
        }

        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult {
            logs.append(request)
            return logResult
        }
    }

    private final class Recorder: @unchecked Sendable {
        var seen: [EffectiveConsent] = []
    }

    private static let bannerId = "6f1c2b8e-3a4d-4e5f-9a0b-1c2d3e4f5a6b"

    private var now: Int64 = 1_700_000_000_000
    private var storage = InMemoryConsentStorage()
    private var api = FakeApi()
    private var ids = 0

    override func setUp() {
        super.setUp()
        now = 1_700_000_000_000
        storage = InMemoryConsentStorage()
        api = FakeApi()
        ids = 0
    }

    private func sdk(_ options: CookieBeamOptions = CookieBeamOptions(publicBannerId: CookieBeamConsentTests.bannerId)) -> CookieBeamConsent {
        CookieBeamConsent(
            options: options,
            storage: storage,
            api: api,
            clock: { [unowned self] in self.now },
            newConsentId: { [unowned self] in
                self.ids += 1
                return "consent-\(self.ids)"
            }
        )
    }

    private func hasPendingLog() -> Bool {
        storage.snapshot().keys.contains { $0.hasSuffix("pending-log") }
    }

    // android: refresh before a choice asks for consent and applies the opt-in Consent Mode default
    func testRefreshBeforeAChoiceAsksForConsentAndAppliesTheOptInConsentModeDefault() async throws {
        let consent = sdk()
        let recorder = Recorder()
        consent.addListener { recorder.seen.append($0) }

        let effective = try await consent.refresh()

        XCTAssertTrue(effective.decision.needsBanner)
        XCTAssertEqual(effective.decision.reason, .noStoredConsent)
        XCTAssertEqual(effective.grantedCategories, ["necessary"])
        XCTAssertEqual(effective.consentMode, Fixtures.de.consentMode.defaults)
        XCTAssertEqual(recorder.seen, [effective])
        XCTAssertTrue(api.logs.isEmpty, "nothing is logged before a choice")
    }

    // android: acceptAll stores, logs with platform and sdk version, and notifies
    func testAcceptAllStoresLogsWithPlatformAndSdkVersionAndNotifies() async throws {
        let consent = sdk()
        try await consent.refresh()
        let recorder = Recorder()
        consent.addListener { recorder.seen.append($0) }

        let state = try await consent.acceptAll()

        XCTAssertEqual(state.method, .acceptAll)
        XCTAssertEqual(state.consentId, "consent-1")
        XCTAssertEqual(state.consentRevision, 3)
        XCTAssertEqual(state.regionalRuleId, "eu-gdpr")
        XCTAssertEqual(consent.storedState(), state)
        XCTAssertFalse(try consent.bannerDecision().needsBanner)

        XCTAssertEqual(api.logs.count, 1)
        let log = try XCTUnwrap(api.logs.first)
        XCTAssertEqual(log.bannerId, "123e4567-e89b-42d3-a456-426614174000", "the v1 log takes the internal banner id")
        XCTAssertEqual(log.platform, "ios")
        XCTAssertEqual(log.sdkVersion, CookieBeamSdk.version)
        XCTAssertEqual(log.consentChoices, ["necessary": true, "analytics": true, "marketing": true, "preferences": true])
        XCTAssertEqual(log.language, "de")
        XCTAssertEqual(log.timestamp, "2023-11-14T22:13:20Z")

        XCTAssertEqual(recorder.seen.count, 1)
        let last = try XCTUnwrap(recorder.seen.first)
        XCTAssertEqual(last.grantedCategories, ["necessary", "analytics", "marketing", "preferences"])
        XCTAssertTrue(last.consentMode.values.values.allSatisfy { $0 })
        XCTAssertTrue(try consent.isGranted("marketing"))
    }

    // android: rejectAll keeps only required categories and the consent id survives later changes
    func testRejectAllKeepsOnlyRequiredCategoriesAndTheConsentIdSurvivesLaterChanges() async throws {
        let consent = sdk()
        try await consent.refresh()
        let first = try await consent.rejectAll()
        XCTAssertEqual(first.method, .rejectAll)
        XCTAssertEqual(first.grantedCategories, ["necessary"])
        XCTAssertEqual(try consent.effectiveConsent().grantedCategories, ["necessary"])
        XCTAssertFalse(try consent.effectiveConsent().consentMode.isGranted(.analyticsStorage))

        let second = try await consent.save(["analytics": true])
        XCTAssertEqual(second.consentId, first.consentId)
        XCTAssertEqual(api.logs.count, 2)
    }

    // android: save normalizes the selection
    func testSaveNormalizesTheSelection() async throws {
        let consent = sdk()
        try await consent.refresh()
        let state = try await consent.save(["necessary": false, "analytics": true, "unknown": true])
        XCTAssertEqual(state.choices, ["necessary": true, "analytics": true, "marketing": false, "preferences": false])
        XCTAssertEqual(state.method, .custom)
        let all = try await consent.save(["analytics": true, "marketing": true, "preferences": true])
        XCTAssertEqual(all.method, .acceptAll)
        let none = try await consent.save([:])
        XCTAssertEqual(none.method, .rejectAll)
    }

    // android: methods that need a config fail clearly before refresh
    func testMethodsThatNeedAConfigFailClearlyBeforeRefresh() async {
        do {
            _ = try await sdk().acceptAll()
            XCTFail("acceptAll must throw before refresh")
        } catch {
            XCTAssertEqual(error as? CookieBeamConsentError, .notRefreshed)
        }
    }

    // android: revalidates with the ETag and falls back to the cached config offline
    func testRevalidatesWithTheETagAndFallsBackToTheCachedConfigOffline() async throws {
        try await sdk().refresh()
        XCTAssertEqual(api.fetches, [nil])

        let second = sdk()
        try await second.refresh()
        XCTAssertEqual(api.fetches.last, "\"v1\"", "the cached ETag is sent")
        XCTAssertNotNil(second.config)

        api.failFetch = true
        let offline = sdk()
        try await offline.refresh()
        XCTAssertEqual(offline.config, Fixtures.de)
    }

    // android: no config at all is reported
    func testNoConfigAtAllIsReported() async {
        api.failFetch = true
        await assertConfigUnavailable(sdk())
        api.failFetch = false
        api.notFound = true
        await assertConfigUnavailable(sdk())
    }

    private func assertConfigUnavailable(_ consent: CookieBeamConsent, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await consent.refresh()
            XCTFail("refresh must throw", file: file, line: line)
        } catch let error as CookieBeamConsentError {
            guard case .configUnavailable = error else {
                return XCTFail("unexpected \(error)", file: file, line: line)
            }
        } catch {
            XCTFail("unexpected \(error)", file: file, line: line)
        }
    }

    // android: a revision bump asks again and stale choices stop applying
    func testARevisionBumpAsksAgainAndStaleChoicesStopApplying() async throws {
        let consent = sdk()
        try await consent.refresh()
        try await consent.acceptAll()

        api.configBody = Fixtures.edit(Fixtures.deJson, ["version.consentRevision": 4])
        api.etag = "\"v2\""
        let effective = try await consent.refresh()

        XCTAssertEqual(effective.decision.reason, .revisionChanged)
        XCTAssertEqual(effective.grantedCategories, ["necessary"])
    }

    // android: a hidden region auto-grants without logging a user choice
    func testAHiddenRegionAutoGrantsWithoutLoggingAUserChoice() async throws {
        api.configBody = Fixtures.edit(Fixtures.deJson, [
            "regional.showBanner": false,
            "regional.ruleId": "jp-hidden",
            "regional.defaultGrantedCategories": ["necessary", "analytics"],
        ])
        let consent = sdk()
        let effective = try await consent.refresh()

        XCTAssertFalse(effective.decision.needsBanner)
        XCTAssertEqual(effective.grantedCategories, ["necessary", "analytics"])
        XCTAssertTrue(effective.consentMode.isGranted(.analyticsStorage))
        XCTAssertEqual(consent.storedState()?.method, .autoGrant)
        XCTAssertTrue(api.logs.isEmpty)
    }

    // android: in a hidden region a user's reject wins over the auto-grant until it expires
    func testInAHiddenRegionAUsersRejectWinsOverTheAutoGrantUntilItExpires() async throws {
        api.configBody = Fixtures.edit(Fixtures.deJson, [
            "regional.showBanner": false,
            "regional.ruleId": "jp-hidden",
            "regional.defaultGrantedCategories": ["necessary", "analytics"],
        ])
        let consent = sdk()
        try await consent.refresh()

        try await consent.rejectAll(source: .preferences)
        var effective = try consent.effectiveConsent()
        XCTAssertFalse(effective.decision.needsBanner)
        XCTAssertEqual(effective.decision.reason, .upToDate)
        XCTAssertEqual(effective.grantedCategories, ["necessary"])
        XCTAssertFalse(effective.consentMode.isGranted(.analyticsStorage))

        effective = try await consent.refresh()
        XCTAssertEqual(effective.grantedCategories, ["necessary"], "the choice survives the next launch")
        XCTAssertEqual(consent.storedState()?.method, .rejectAll)

        now += 183 * Fixtures.dayMs
        effective = try await consent.refresh()
        XCTAssertEqual(effective.decision.reason, .hiddenRegion)
        XCTAssertEqual(effective.grantedCategories, ["necessary", "analytics"], "an expired choice gives way to the auto-grant")
        XCTAssertEqual(consent.storedState()?.method, .autoGrant)
    }

    // android: before a config is loaded the fallback Consent Mode denies everything unless a current decision exists
    func testBeforeAConfigIsLoadedTheFallbackConsentModeDeniesEverythingUnlessACurrentDecisionExists() async throws {
        let none = sdk().fallbackConsentMode()
        XCTAssertTrue(none.enabled)
        XCTAssertTrue(none.grantedKeys.isEmpty, "no stored decision and no cached config: all denied")

        let first = sdk()
        try await first.refresh()
        try await first.acceptAll()

        // A later launch, before its refresh completes: verified against the cached config.
        let second = sdk()
        XCTAssertNil(second.config)
        XCTAssertTrue(second.fallbackConsentMode().isGranted(.analyticsStorage), "a current decision still applies")

        now += 183 * Fixtures.dayMs
        XCTAssertTrue(second.fallbackConsentMode().grantedKeys.isEmpty, "an expired decision no longer grants anything")

        storage.put(
            "cookiebeam.\(Self.bannerId).production.config",
            Fixtures.edit(Fixtures.deJson, ["version.consentRevision": 4])
        )
        now -= 183 * Fixtures.dayMs
        XCTAssertTrue(second.fallbackConsentMode().grantedKeys.isEmpty, "a decision under an older revision grants nothing")
    }

    // android: a failed refresh tells listeners so they can apply the fallback
    func testAFailedRefreshTellsListenersSoTheyCanApplyTheFallback() async throws {
        let first = sdk()
        try await first.refresh()
        try await first.acceptAll()
        now += 183 * Fixtures.dayMs

        api.notFound = true
        let second = sdk()
        final class Seen: @unchecked Sendable {
            var failures: [CookieBeamConsentError] = []
            var changes: [EffectiveConsent] = []
        }
        let seen = Seen()
        second.addConfigUnavailableListener { seen.failures.append($0) }
        second.addListener({ seen.changes.append($0) }, onConfigUnavailable: { seen.failures.append($0) })
        await assertConfigUnavailable(second)

        XCTAssertEqual(seen.failures.count, 2, "both the standalone and the combined listener are told")
        XCTAssertEqual(seen.failures.first, seen.failures.last)
        XCTAssertTrue(seen.changes.isEmpty)
        XCTAssertTrue(second.fallbackConsentMode().grantedKeys.isEmpty, "an expired grant from an earlier launch is withdrawn")

        // A plain change listener is still added and removed as before.
        let plain = second.addListener { seen.changes.append($0) }
        second.removeListener(plain)
    }

    // iOS has no listener interfaces to wrap: the combined listener is one token for both
    // callbacks, so this checks the dispatch and that removing the token removes both.
    // android: a dispatching wrapper of a combined listener forwards failed refreshes until removed
    func testACombinedListenerForwardsFailedRefreshesUntilRemoved() async {
        final class Seen: @unchecked Sendable {
            var dispatched: [String] = []
            var failures: [CookieBeamConsentError] = []
        }
        let seen = Seen()
        let dispatch: (@escaping () -> Void) -> Void = { task in
            seen.dispatched.append("task")
            task()
        }

        api.notFound = true
        let consent = sdk()
        let token = consent.addListener({ _ in }, onConfigUnavailable: { error in
            dispatch { seen.failures.append(error) }
        })
        await assertConfigUnavailable(consent)
        XCTAssertEqual(seen.failures.count, 1)
        XCTAssertEqual(seen.dispatched, ["task"], "delivered through the dispatcher")

        consent.removeListener(token)
        await assertConfigUnavailable(consent)
        XCTAssertEqual(seen.failures.count, 1, "removed for both callbacks")
    }

    // android: opt-out region pre-grants the default categories until the user decides
    func testOptOutRegionPreGrantsTheDefaultCategoriesUntilTheUserDecides() async throws {
        api.configBody = Fixtures.usCaJson
        // Android passes Platform.IOS here; on iOS the default is .ios, so check an explicit override.
        let consent = sdk(CookieBeamOptions(publicBannerId: Self.bannerId, platform: .reactNative))
        let effective = try await consent.refresh()
        XCTAssertTrue(effective.decision.needsBanner)
        XCTAssertEqual(effective.grantedCategories, ["necessary", "preferences"])
        XCTAssertTrue(effective.consentMode.isGranted(.functionalityStorage))

        try await consent.rejectAll()
        XCTAssertEqual(api.logs.count, 1)
        XCTAssertEqual(api.logs.first?.platform, "react-native")
    }

    // android: a failed log is kept and retried on the next refresh, a rejected one is dropped
    func testAFailedLogIsKeptAndRetriedOnTheNextRefreshARejectedOneIsDropped() async throws {
        api.logResult = .retryable(reason: "HTTP 503")
        let consent = sdk()
        try await consent.refresh()
        try await consent.acceptAll()
        XCTAssertEqual(api.logs.count, 1)
        XCTAssertTrue(hasPendingLog())

        api.logResult = .logged()
        try await consent.refresh()
        XCTAssertEqual(api.logs.count, 2)
        XCTAssertFalse(hasPendingLog())

        api.logResult = .rejected(status: 404, body: nil)
        try await consent.rejectAll()
        XCTAssertFalse(hasPendingLog())
        let flushed = await consent.flushPendingLog()
        XCTAssertNil(flushed)
    }

    // android: reset forgets the decision
    func testResetForgetsTheDecision() async throws {
        let consent = sdk()
        try await consent.refresh()
        try await consent.acceptAll()
        consent.reset()
        XCTAssertNil(consent.storedState())
        XCTAssertTrue(try consent.bannerDecision().needsBanner)
    }

    // android: storage is namespaced per banner and environment
    func testStorageIsNamespacedPerBannerAndEnvironment() async throws {
        let consent = sdk(CookieBeamOptions(publicBannerId: Self.bannerId, environment: "staging"))
        try await consent.refresh()
        try await consent.acceptAll()
        XCTAssertTrue(storage.snapshot().keys.allSatisfy { $0.hasPrefix("cookiebeam.\(Self.bannerId).staging.") })
        XCTAssertNotNil(consent.storedState())
    }

    // ios-only: listeners can be removed
    func testListenersCanBeRemoved() async throws {
        let consent = sdk()
        let recorder = Recorder()
        let token = consent.addListener { recorder.seen.append($0) }
        try await consent.refresh()
        consent.removeListener(token)
        try await consent.acceptAll()
        XCTAssertEqual(recorder.seen.count, 1)
    }

    // ios-only: timestamps match Java's Instant.toString()
    func testTimestampsMatchJavaInstantFormatting() {
        XCTAssertEqual(CookieBeamConsent.iso8601(1_700_000_000_000), "2023-11-14T22:13:20Z")
        XCTAssertEqual(CookieBeamConsent.iso8601(1_700_000_000_123), "2023-11-14T22:13:20.123Z")
    }

    // ios-only: UserDefaults storage round-trips
    func testUserDefaultsStorageRoundTrips() throws {
        let suite = "cookiebeam.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = UserDefaultsConsentStorage(defaults: defaults)
        XCTAssertNil(storage.get("k"))
        storage.put("k", "v1")
        storage.put("k", "v2")
        XCTAssertEqual(storage.get("k"), "v2")
        storage.remove("k")
        XCTAssertNil(storage.get("k"))
    }

    #if canImport(Security)
    // ios-only: Keychain storage round-trips (Apple platforms only; not built on Linux)
    func testKeychainStorageRoundTrips() {
        let storage = KeychainConsentStorage(service: "com.cookiebeam.consent.tests.\(UUID().uuidString)")
        defer { storage.remove("k") }
        XCTAssertNil(storage.get("k"))
        storage.put("k", "v1")
        storage.put("k", "v2")
        XCTAssertEqual(storage.get("k"), "v2")
        storage.remove("k")
        XCTAssertNil(storage.get("k"))
    }
    #endif
}
