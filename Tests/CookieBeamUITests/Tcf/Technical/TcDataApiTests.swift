#if canImport(JavaScriptCore)
import Foundation
import XCTest
@testable import CookieBeam

final class TcDataApiTests: TcfPlatformTest {
    final class Api: ConsentApi, @unchecked Sendable {
        let body: String
        init() throws {
            var root = try XCTUnwrap(TcfFixture.json("mobile-config-v1-de.json") as? [String: Any])
            root["tcf"] = try TcfFixture.json("tcf/configs/validation-staging.json")
            body = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        }
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: body, etag: nil) }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult { .fetched(body: try TcfFixture.read("tcf/gvl/synthetic-v100.json"), etag: nil) }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    func testReadStreamsClearAndSingleEnabledInstance() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let api = try Api(); let config = try MobileConfig.parse(api.body)
        let options = CookieBeamOptions(publicBannerId: config.banner.publicId)
        let sdk = try CookieBeamConsent(options: options, storage: durableStorage(), api: api,
            tcf: .init(enabled: true), clock: { TcfFixture.now })
        try sdk.installTcfBinding(TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api,
            persistence: store, cacheDirectory: directory, clock: { TcfFixture.now }, codec: codec, identityResolver: { _ in 4095 }))
        XCTAssertThrowsError(try CookieBeamConsent(options: .init(publicBannerId: "second", environment: "another"), storage: InMemoryConsentStorage(), api: api, tcf: .init(enabled: true))) { error in
            guard case CookieBeamConsentError.tcfAlreadyEnabled = error else { return XCTFail("Expected single enabled instance guard") }
        }
        let category = CookieBeamConsent(options: options, storage: InMemoryConsentStorage(), api: api)
        _ = try await category.refresh()
        _ = try await category.rejectAll()
        XCTAssertEqual(category.tcfStatus, .dormant)
        _ = try await sdk.refresh()
        var changes = sdk.tcDataUpdates.makeAsyncIterator()
        let before = await changes.next()
        XCTAssertEqual(before ?? nil, sdk.tcData)
        try await sdk.commitTcfAction(.acceptAll, screen: 1)
        let accepted = await changes.next()
        XCTAssertEqual(accepted ?? nil, sdk.tcData)
        XCTAssertEqual(sdk.tcData?.tcString, UserDefaults.standard.string(forKey: "IABTCF_TCString"))
        try await sdk.commitTcfAction(.rejectAll, screen: 2)
        let rejected = await changes.next()
        XCTAssertEqual(rejected ?? nil, sdk.tcData)
        XCTAssertEqual(sdk.tcData?.purposeConsents, [])
        try sdk.clearTcfKeys()
        XCTAssertTrue(try publicValues().isEmpty)
        XCTAssertNil(sdk.tcData)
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
