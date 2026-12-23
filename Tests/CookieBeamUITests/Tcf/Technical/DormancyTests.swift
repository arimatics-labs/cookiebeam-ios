#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

final class DormancyTests: TcfPlatformTest {
    private final class Api: ConsentApi, @unchecked Sendable {
        let body: String
        var gvlRequests = 0
        init(banner: String, environment: String) throws {
            var root = try XCTUnwrap(TcfFixture.json("mobile-config-v1-de.json") as? [String: Any])
            root["banner"] = ["publicId": banner, "id": banner]
            root["environment"] = ["slug": environment, "isProduction": environment == "production" || environment == "default"]
            root["tcf"] = try TcfFixture.json("tcf/configs/validation-staging.json")
            body = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        }
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: body, etag: nil) }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult { gvlRequests += 1; throw CocoaError(.fileReadUnknown) }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    // Since #6316 every banner resolves CMP 526, so TCF dormancy is the app's choice: an app that doesn't turn
    // TCF on (no TcfOptions, or `enabled: false`) keeps the category UI and never gets IAB keys or a GVL fetch,
    // on any environment. Mirrors Android's DormancyTest.
    @MainActor func testAppsWithoutTcfKeepCategoryUiAndNeverCreateIabKeysInAnyEnvironment() async throws {
        let validation = "2a7ccf5b-eecd-457d-b09e-684195483e6b"
        for banner in ["ordinary-publisher", validation] {
            for environment in ["production", "staging", "default"] {
                XCTAssertEqual(CmpIdentity.resolve(banner, environment, environment != "staging"), 526)
                for tcf in [nil, TcfOptions(enabled: false)] as [TcfOptions?] {
                    try await checkDormant(banner: banner, environment: environment, tcf: tcf)
                }
            }
        }
    }
    @MainActor private func checkDormant(banner: String, environment: String, tcf: TcfOptions?) async throws {
        let api = try Api(banner: banner, environment: environment)
        let storage = InMemoryConsentStorage()
        let options = CookieBeamOptions(publicBannerId: banner, environment: environment)
        let sdk = try tcf.map { try CookieBeamConsent(options: options, storage: storage, api: api, tcf: $0) }
            ?? CookieBeamConsent(options: options, storage: storage, api: api)
        // The fixture's in-memory journal: an unsigned simulator test bundle can't use the Keychain
        // (it reads `.unreadable`), and Keychain access isn't the property under test here.
        let model = try TcfConsentModel(consent: sdk, persistence: store)
        _ = try await sdk.refresh()
        XCTAssertEqual(sdk.tcfStatus, .dormant)
        XCTAssertNil(sdk.tcData)
        XCTAssertTrue(try publicValues().isEmpty)
        XCTAssertEqual(api.gvlRequests, 0)
        XCTAssertTrue(model.showBannerIfNeeded())
        XCTAssertTrue(model.categoryPresented)
        XCTAssertFalse(model.tcfPresented)
        let rejected = await model.categoryModel.rejectAll()
        XCTAssertTrue(rejected)
        XCTAssertTrue(try publicValues().isEmpty)
        XCTAssertFalse(storage.snapshot().values.contains { $0.contains("tcString") })
    }
}
#endif
