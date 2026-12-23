#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam

final class TcfDisplayLanguageIntegrationTests: TcfPlatformTest {
    private final class Api: ConsentApi, @unchecked Sendable {
        let body: String; let gvl: String
        var requestedPath: String?
        init() throws {
            var root = try XCTUnwrap(TcfFixture.json("mobile-config-v1-de.json") as? [String: Any])
            var tcf = try TcfFixture.config().raw
            var metadata = try XCTUnwrap(tcf["gvl"] as? [String: Any])
            metadata["url"] = "/api/v1/mobile/tcf/gvl?bannerId=native-fixture&env=staging&lang=zz"
            tcf["gvl"] = metadata; root["tcf"] = tcf
            root["language"] = ["requested": "zz", "resolved": "zz", "default": "en", "available": ["en", "zz"]]
            body = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
            var display = try TcfFixture.gvl().raw; display["language"] = "en"
            gvl = String(decoding: try JSONSerialization.data(withJSONObject: display), as: UTF8.self)
        }
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: body, etag: nil) }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult { requestedPath = path; return .fetched(body: gvl, etag: nil) }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    func testMissingOfficialTranslationRecordsTheDisplayedEnglishLanguage() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let api = try Api(); let config = try MobileConfig.parse(api.body)
        let options = CookieBeamOptions(publicBannerId: config.banner.publicId, language: "zz")
        let sdk = try CookieBeamConsent(options: options, storage: durableStorage(), api: api, tcf: .init(enabled: true), clock: { TcfFixture.now })
        try sdk.installTcfBinding(TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api,
            persistence: store, cacheDirectory: directory, clock: { TcfFixture.now }, codec: codec, identityResolver: { _ in 4095 }))
        _ = try await sdk.refresh()
        XCTAssertTrue(api.requestedPath?.contains("lang=zz") == true)
        try await sdk.commitTcfAction(.rejectAll, screen: 2)
        let decoded = try codec.call("decode", XCTUnwrap(sdk.tcData?.tcString))
        // Required behaviour. This deliberately exposes the Foundation bridge's current
        // use of MobileConfig.language.resolved instead of DeviceGvl.language.
        XCTAssertEqual(decoded["consentLanguage"] as? String, "EN")
    }
    /// Committing a TCF action needs durable private writes (journal before public keys), which the
    /// in-memory store refuses by design; a throwaway defaults suite is durable.
    private func durableStorage() -> UserDefaultsConsentStorage {
        let suite = "cookiebeam-tests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return UserDefaultsConsentStorage(defaults: UserDefaults(suiteName: suite)!)
    }
}
#endif
