import Foundation
import XCTest
@testable import CookieBeam
final class TcfBindingTests: XCTestCase {
    private final class Api: ConsentApi, @unchecked Sendable {
        var calls = 0
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .notModified }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult {
            calls += 1; return .fetched(body: Fixtures.read("tcf/gvl/synthetic-v100.json"), etag: "gvl100")
        }
    }
    // android: bindingLoadsCachedSnapshotAndRevalidatesBeforeActions
    func testBindingLoadsCachedSnapshotAndRevalidatesBeforeActions() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TcfLifecycleTests.Store(); let api = Api()
        let body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        let config = try MobileConfig.parse(body)
        let options = CookieBeamOptions(publicBannerId: config.banner.publicId)
        let binding = TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api, persistence: store, cacheDirectory: directory, clock: { 1609459200000 }, codec: TcfLifecycleTests.Codec(), identityResolver: { _ in 4095 })
        try binding.configure(config, body: body)
        XCTAssertEqual(binding.decision.status, .notReady)
        await binding.refresh()
        XCTAssertEqual(binding.decision.status, .awaitingAction)
        let record = try binding.act(.rejectAll, screen: 1, language: "en")
        XCTAssertEqual(record.method, "reject_all"); XCTAssertEqual(api.calls, 1)
        let restarted = TcfBinding(options: options, tcfOptions: .init(enabled: true), api: api, persistence: store, cacheDirectory: directory, clock: { 1609459200000 }, codec: TcfLifecycleTests.Codec(), identityResolver: { _ in 4095 })
        try restarted.configure(config, body: body)
        XCTAssertEqual(restarted.decision.status, .current)
        XCTAssertEqual(restarted.data?.tcString, record.tcString)
        XCTAssertEqual(api.calls, 1)
        let before = store.keys
        restarted.suspend()
        XCTAssertEqual(restarted.decision.status, .notReady)
        XCTAssertNil(restarted.data)
        XCTAssertThrowsError(try restarted.act(.acceptAll, screen: 1, language: "en"))
        XCTAssertEqual(store.keys, before)
    }
}
