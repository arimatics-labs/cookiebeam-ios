import XCTest
@testable import CookieBeam

/// Mirrors `ConsentSyncTest.kt` (Android): consent sync with the v1 consent log, request fields,
/// receipts and the shared response fixtures.
final class ConsentSyncTests: XCTestCase {
    private final class RecordingApi: ConsentApi, @unchecked Sendable {
        var result: ConsentLogResult
        var logs: [ConsentLogRequest] = []
        var onLog: (() -> Void)?

        init(result: ConsentLogResult = .logged()) {
            self.result = result
        }

        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            .fetched(body: Fixtures.deJson, etag: nil)
        }

        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult {
            onLog?()
            logs.append(request)
            return result
        }
    }

    private final class Order: @unchecked Sendable {
        var events: [String] = []
    }

    private var storage = InMemoryConsentStorage()

    override func setUp() {
        super.setUp()
        storage = InMemoryConsentStorage()
    }

    private func sdk(_ api: ConsentApi, _ options: CookieBeamOptions? = nil) -> CookieBeamConsent {
        CookieBeamConsent(
            options: options ?? CookieBeamOptions(publicBannerId: Fixtures.de.banner.publicId),
            storage: storage,
            api: api,
            clock: { 1_738_368_000_000 },
            newConsentId: { "b6f0c1d2-7a1e-4c55-9f00-0123456789ab" }
        )
    }

    private func json(_ request: ConsentLogRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: request.encoded()) as? [String: Any])
    }

    private func fixture(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Fixtures.read(name).utf8)) as? [String: Any])
    }

    // android: the SDK version matches the Gradle release version
    func testTheSdkVersionMatchesTheReleaseVersion() throws {
        // iOS has no Gradle build: the release version is the podspec's.
        let podspec = try String(
            contentsOf: Fixtures.sdksDirectory.appendingPathComponent("ios/CookieBeam.podspec"),
            encoding: .utf8
        )
        XCTAssertTrue(podspec.contains("s.version          = '\(CookieBeamSdk.version)'"), "podspec and CookieBeamSdk.version agree")
        XCTAssertNotNil(
            CookieBeamSdk.version.range(of: "^[0-9A-Za-z.+_-]{1,32}$", options: .regularExpression),
            "accepted by the consent log's sdkVersion rule"
        )
    }

    // android: requests match the shared request fixtures field for field
    func testRequestsMatchTheSharedRequestFixturesFieldForField() async throws {
        let api = RecordingApi()
        let consent = sdk(api)
        try await consent.refresh()
        try await consent.rejectAll()
        XCTAssertEqual(api.logs.count, 1)
        let sent = try json(try XCTUnwrap(api.logs.first))
        let expected = try fixture("consent-log/request-reject-all.json")
        XCTAssertEqual(
            Set(sent.keys),
            Set(expected.keys),
            "the SDK sends exactly the documented fields (receipt fields are omitted when off)"
        )
        XCTAssertEqual(sent["consentChoices"] as? [String: Bool], expected["consentChoices"] as? [String: Bool])
        for field in ["method", "collectionMethod", "language", "bannerId"] {
            XCTAssertEqual(sent[field] as? String, expected[field] as? String, field)
        }
        // The fixture is an Android request; iOS sends its own platform name.
        XCTAssertEqual(sent["platform"] as? String, "ios")
    }

    // android: receipts are requested when enabled and the last one is kept
    func testReceiptsAreRequestedWhenEnabledAndTheLastOneIsKept() async throws {
        let issued = ConsentLogResult.fromSuccessBody(Fixtures.read("consent-log/response-201-receipt-issued.json"))
        let api = RecordingApi(result: issued)
        let consent = sdk(api, CookieBeamOptions(
            publicBannerId: Fixtures.de.banner.publicId,
            requestReceipts: true,
            receiptAudience: "https://example.com"
        ))
        try await consent.refresh()
        XCTAssertNil(consent.lastReceipt())

        try await consent.save(["analytics": true, "preferences": true])

        XCTAssertEqual(api.logs.count, 1)
        let request = try XCTUnwrap(api.logs.first)
        XCTAssertEqual(request.receipt, true)
        XCTAssertEqual(request.receiptAudience, "https://example.com")
        XCTAssertEqual(request.consentId, "b6f0c1d2-7a1e-4c55-9f00-0123456789ab")
        let receipt = try XCTUnwrap(consent.lastReceipt())
        XCTAssertEqual(receipt.token, "fixture-header.fixture-payload.fixture-signature")
        XCTAssertEqual(receipt.audience, "https://example.com")
        XCTAssertEqual(receipt.consentLogId, "0b6d1f2e-3c4d-4e5f-8a9b-0c1d2e3f4a5b")

        consent.reset()
        XCTAssertNil(consent.lastReceipt(), "reset forgets the receipt")
    }

    // android: parses every shared response fixture
    func testParsesEverySharedResponseFixture() throws {
        guard case let .logged(id, receipt?, nil) = ConsentLogResult.fromSuccessBody(
            Fixtures.read("consent-log/response-201-receipt-issued.json")
        ) else {
            return XCTFail("issued receipt not parsed")
        }
        XCTAssertEqual(id, "0b6d1f2e-3c4d-4e5f-8a9b-0c1d2e3f4a5b")
        XCTAssertEqual(receipt.recordedAt, "2025-01-20T09:31:01.000Z")

        guard case let .logged(_, nil, reason) = ConsentLogResult.fromSuccessBody(
            Fixtures.read("consent-log/response-201-receipt-unavailable.json")
        ) else {
            return XCTFail("unavailable receipt not parsed")
        }
        XCTAssertEqual(reason, "signing_unavailable")

        XCTAssertEqual(
            ConsentLogResult.fromSuccessBody(Fixtures.read("consent-log/response-200-not-stored.json")),
            .notStored(reason: "monthly_limit")
        )
        XCTAssertEqual(ConsentLogResult.fromSuccessBody("not json"), .logged())
    }

    // android: a not-stored record is not retried
    func testANotStoredRecordIsNotRetried() async throws {
        let api = RecordingApi(result: .notStored(reason: "monthly_limit"))
        let consent = sdk(api)
        try await consent.refresh()
        try await consent.acceptAll()
        XCTAssertFalse(storage.snapshot().keys.contains { $0.hasSuffix("pending-log") })
    }

    // android: listeners see the new state before the consent log is sent
    func testListenersSeeTheNewStateBeforeTheConsentLogIsSent() async throws {
        let order = Order()
        let api = RecordingApi()
        api.onLog = { order.events.append("log") }
        let consent = sdk(api)
        try await consent.refresh()
        consent.addListener { order.events.append("listener:\($0.grantedCategories.contains("analytics"))") }
        try await consent.acceptAll()
        XCTAssertEqual(order.events, ["listener:true", "log"])
    }

    // android: the request fixture with a receipt is what the SDK sends for a changed custom choice
    func testTheRequestFixtureWithAReceiptIsWhatTheSdkSendsForAChangedCustomChoice() async throws {
        let api = RecordingApi()
        let consent = sdk(api, CookieBeamOptions(publicBannerId: Fixtures.de.banner.publicId, language: "en", requestReceipts: true))
        try await consent.refresh()
        try await consent.rejectAll()
        try await consent.save(["analytics": true, "preferences": true])
        let sent = try json(try XCTUnwrap(api.logs.last))
        let expected = try fixture("consent-log/request-custom-with-receipt.json")
        XCTAssertEqual(Set(sent.keys), Set(expected.keys))
        XCTAssertEqual(sent["consentChoices"] as? [String: Bool], expected["consentChoices"] as? [String: Bool])
        for field in ["method", "collectionMethod"] {
            XCTAssertEqual(sent[field] as? String, expected[field] as? String, field)
        }
        XCTAssertEqual(sent["receipt"] as? Bool, true)
        XCTAssertEqual(expected["receipt"] as? Bool, true)
    }

    // ios-only: plain http is refused for anything but a loopback test server
    func testPlainHttpIsAllowedOnlyForLoopback() {
        XCTAssertTrue(HttpConsentApi.isAllowedBaseUrl("https://cookiebeam.com"))
        XCTAssertTrue(HttpConsentApi.isAllowedBaseUrl("http://127.0.0.1:8080"))
        XCTAssertTrue(HttpConsentApi.isAllowedBaseUrl("http://localhost:3000"))
        XCTAssertFalse(HttpConsentApi.isAllowedBaseUrl("http://cookiebeam.com"))
        XCTAssertFalse(HttpConsentApi.isAllowedBaseUrl("ftp://cookiebeam.com"))
        XCTAssertFalse(HttpConsentApi.isAllowedBaseUrl("cookiebeam.com"))
    }
}
