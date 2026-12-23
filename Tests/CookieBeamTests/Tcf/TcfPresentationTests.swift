import Foundation
import XCTest
@testable import CookieBeam

final class PresentationFixture {
    final class Clock { var now: Int64 = 1609459200000 }
    final class Api: ConsentApi, @unchecked Sendable {
        var gvlBody = Fixtures.edit(Fixtures.read("tcf/gvl/synthetic-v100.json"), ["language": "en"])
        var body = Fixtures.edit(Fixtures.deJson, ["tcf": Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json"))])
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult { .fetched(body: body, etag: nil) }
        func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult { .fetched(body: gvlBody, etag: nil) }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
    }
    let clock = Clock(); let api = Api(); let store = TcfLifecycleTests.Store()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let binding: TcfBinding
    init(codec: TcfCodec = TcfLifecycleTests.Codec()) throws {
        let config = try MobileConfig.parse(api.body)
        let clock = self.clock
        binding = TcfBinding(options: .init(publicBannerId: config.banner.publicId), tcfOptions: .init(enabled: true),
            api: api, persistence: store, cacheDirectory: directory, clock: { clock.now }, codec: codec, identityResolver: { _ in 4095 })
        try configure()
    }
    func configure() throws { try binding.configure(MobileConfig.parse(api.body), body: api.body) }
    deinit { try? FileManager.default.removeItem(at: directory) }
}
final class TcfPresentationTests: XCTestCase {
    // android: snapshotIsDetachedScopedAndUnavailableWhenStale
    func testSnapshotIsDetachedScopedAndUnavailableWhenStale() async throws {
        let f = try PresentationFixture()
        XCTAssertNil(f.binding.presentationSnapshot())
        await f.binding.refresh()
        let first = try XCTUnwrap(f.binding.presentationSnapshot())
        XCTAssertEqual(first.displayLanguage, "en")
        XCTAssertEqual(first.layer.vendorIds, [1,2,3,5])
        XCTAssertNil(first.tcData?.tcString)
        XCTAssertEqual(first.revision, f.binding.presentationSnapshot()?.revision)
        var detached = first.config; detached.raw["consentLifetimeDays"] = 1
        XCTAssertEqual(first.config.lifetimeDays, 365)
        _ = try f.binding.act(.acceptAll, screen: 1, language: "en", expectedRevision: first.revision)
        let saved = try XCTUnwrap(f.binding.presentationSnapshot())
        XCTAssertNotNil(saved.tcData?.tcString); XCTAssertNil(first.tcData?.tcString)
        XCTAssertNotEqual(first.revision, saved.revision)
        let keys = f.store.keys
        XCTAssertThrowsError(try f.binding.act(.rejectAll, screen: 2, language: "en", expectedRevision: first.revision))
        XCTAssertEqual(keys, f.store.keys)
        f.clock.now += 604800001
        XCTAssertNil(f.binding.presentationSnapshot())
        f.binding.suspend(); XCTAssertNil(f.binding.presentationSnapshot())
    }
}
