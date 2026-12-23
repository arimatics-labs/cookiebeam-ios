import XCTest
@testable import CookieBeam

/// Mirrors `ConformanceTest.kt` (Android): runs the conformance cases every CookieBeam SDK shares
/// (`sdks/contract/fixtures/conformance/`) against this SDK.
final class ConformanceTests: XCTestCase {
    /// Serves one config fixture; records consent logs.
    private final class StaticApi: ConsentApi, @unchecked Sendable {
        var logs: [ConsentLogRequest] = []
        private let body: String

        init(file: String) {
            body = Fixtures.read(file)
        }

        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            .fetched(body: body, etag: nil)
        }

        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult {
            logs.append(request)
            return .logged()
        }
    }

    private func cases(_ file: String) throws -> [[String: Any]] {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Fixtures.read("conformance/\(file)").utf8)) as? [String: Any])
        return try XCTUnwrap(root["cases"] as? [[String: Any]])
    }

    private func epochMs(_ iso: String) throws -> Int64 {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: iso), "bad instant \(iso)")
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private func method(_ wire: String) throws -> ConsentMethod {
        switch wire {
        case "accept_all": return .acceptAll
        case "reject_all": return .rejectAll
        case "custom": return .custom
        case "auto_grant": return .autoGrant
        default: throw XCTSkip("unknown method \(wire)")
        }
    }

    private func source(_ wire: String?) throws -> ConsentSource {
        try XCTUnwrap(ConsentSource(rawValue: wire ?? "banner"), "unknown source \(wire ?? "")")
    }

    private func bools(_ value: Any?) throws -> [String: Bool] {
        try XCTUnwrap(value as? [String: Bool])
    }

    // android: decisions
    func testDecisions() async throws {
        let all = try cases("decisions.json")
        XCTAssertFalse(all.isEmpty)
        for testCase in all {
            let name = testCase["name"] as? String ?? "?"
            let file = try XCTUnwrap(testCase["config"] as? String)
            let config = try MobileConfig.parse(Fixtures.read(file))
            let now = try epochMs(try XCTUnwrap(testCase["now"] as? String))
            let storage = InMemoryConsentStorage()
            if let stored = testCase["stored"] as? [String: Any] {
                let state = ConsentState(
                    consentId: "conformance",
                    choices: try bools(stored["choices"]),
                    decidedAtEpochMs: try epochMs(try XCTUnwrap(stored["decidedAt"] as? String)),
                    consentRevision: try XCTUnwrap(stored["consentRevision"] as? Int),
                    configHash: config.version.configHash,
                    regionalRuleId: stored["regionalRuleId"] as? String,
                    language: config.language.resolved,
                    method: try method(try XCTUnwrap(stored["method"] as? String))
                )
                storage.put("cookiebeam.\(config.banner.publicId).production.state", state.toJson())
            }
            let expect = try XCTUnwrap(testCase["expect"] as? [String: Any])

            let sdk = CookieBeamConsent(
                options: CookieBeamOptions(publicBannerId: config.banner.publicId),
                storage: storage,
                api: StaticApi(file: file),
                clock: { now }
            )
            let effective = try await sdk.refresh()
            XCTAssertEqual(effective.decision.needsBanner, expect["needsBanner"] as? Bool, name)
            XCTAssertEqual(effective.decision.reason.rawValue.lowercased(), expect["reason"] as? String, name)
            XCTAssertEqual(effective.grantedCategories.sorted(), expect["grantedCategories"] as? [String], name)
            XCTAssertEqual(effective.consentMode.toWireMap(), expect["consentMode"] as? [String: String], name)
        }
    }

    // android: actions
    func testActions() async throws {
        let all = try cases("actions.json")
        XCTAssertFalse(all.isEmpty)
        for testCase in all {
            let name = testCase["name"] as? String ?? "?"
            let file = try XCTUnwrap(testCase["config"] as? String)
            let config = try MobileConfig.parse(Fixtures.read(file))
            let api = StaticApi(file: file)
            let sdk = CookieBeamConsent(
                options: CookieBeamOptions(publicBannerId: config.banner.publicId),
                storage: InMemoryConsentStorage(),
                api: api,
                clock: { 1_738_368_000_000 }
            )
            try await sdk.refresh()

            func run(_ action: [String: Any]) async throws {
                let src = try source(action["source"] as? String)
                switch action["type"] as? String {
                case "acceptAll": try await sdk.acceptAll(source: src)
                case "rejectAll": try await sdk.rejectAll(source: src)
                case "save": try await sdk.save(try bools(action["choices"]), source: src)
                case "refresh": try await sdk.refresh()
                default: XCTFail("unknown action in \(name)")
                }
            }
            if let prior = testCase["prior"] as? [String: Any] { try await run(prior) }
            let logsBefore = api.logs.count
            try await run(try XCTUnwrap(testCase["action"] as? [String: Any]))

            let expect = try XCTUnwrap(testCase["expect"] as? [String: Any])
            let state = try XCTUnwrap(sdk.storedState(), name)
            XCTAssertEqual(state.method.rawValue.lowercased(), expect["storedMethod"] as? String, name)
            XCTAssertEqual(state.choices, try bools(expect["choices"]), name)

            guard let expectedLog = expect["log"] as? [String: Any] else {
                XCTAssertEqual(api.logs.count, logsBefore, "\(name): nothing is logged")
                continue
            }
            XCTAssertEqual(api.logs.count, logsBefore + 1, name)
            let log = try XCTUnwrap(api.logs.last)
            XCTAssertEqual(log.consentChoices, state.choices, name)
            XCTAssertEqual(log.bannerId, config.banner.id, name)
            XCTAssertEqual(log.consentId, state.consentId, name)
            XCTAssertEqual(log.method, expectedLog["method"] as? String, name)
            XCTAssertEqual(log.collectionMethod, expectedLog["collectionMethod"] as? String, name)
            XCTAssertEqual(log.language, expectedLog["language"] as? String, name)
            XCTAssertNil(log.receipt, "\(name): receipts are opt-in")
        }
    }
}
