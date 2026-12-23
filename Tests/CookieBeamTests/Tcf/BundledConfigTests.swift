import Foundation
import XCTest
@testable import CookieBeam
final class BundledConfigTests: XCTestCase {
    private final class Api: ConsentApi, @unchecked Sendable {
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { throw URLError(.notConnectedToInternet) }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    // android: bundledConfigurationWorksOfflineOnlyWithinItsBound
    func testBundledConfigurationWorksOfflineOnlyWithinItsBound() async throws {
        let body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        let config = try MobileConfig.parse(body); let time: Int64 = 1609459200000
        let snapshot = GvlSnapshot(body: Fixtures.read("tcf/gvl/synthetic-v100.json"), etag: nil, fetchedAt: time, latestKnownVersion: 100, configuration: body)
        let text = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        // Separate lexical scopes release the enabled process lease between instances.
        do {
            let sdk = try CookieBeamConsent(options: .init(publicBannerId: config.banner.publicId), storage: InMemoryConsentStorage(), api: Api(), tcf: .init(enabled: true, bundledSnapshot: text), clock: { time })
            _ = try await sdk.refresh()
            XCTAssertEqual(sdk.config, config)
        }
        do {
            let sdk = try CookieBeamConsent(options: .init(publicBannerId: config.banner.publicId), storage: InMemoryConsentStorage(), api: Api(), tcf: .init(enabled: true, bundledSnapshot: text), clock: { time + 604800001 })
            do { _ = try await sdk.refresh(); XCTFail("Accepted expired bundled config") } catch {}
        }
    }
}
