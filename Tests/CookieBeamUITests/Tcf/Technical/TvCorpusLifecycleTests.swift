#if canImport(JavaScriptCore)
import Foundation
import XCTest
@testable import CookieBeam

/// Apple TV rows of the shared corpus through the actual `UserDefaults.standard` adapter built with
/// `tv: true`, as `TcfConsentModel` builds it on tvOS. The phone replay (`CorpusLifecycleTests`)
/// cannot catch a TV-only defect: hosted run 41743412627 stored no key at all on Apple TV because the
/// adapter re-validated the TV plan (which carries `IABGPP_2_TCString`) as a phone plan and threw.
final class TvCorpusLifecycleTests: TcfPlatformTest {
    private static let gpp = "IABGPP_2_TCString"
    private var savedGpp: Any?

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedGpp = UserDefaults.standard.object(forKey: Self.gpp)
        UserDefaults.standard.removeObject(forKey: Self.gpp)
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removeObject(forKey: Self.gpp)
        if let savedGpp { UserDefaults.standard.set(savedGpp, forKey: Self.gpp) }
        try super.tearDownWithError()
    }

    func testAllTestIdentityTvCasesThroughActualStandardDefaults() throws {
        let cases = try XCTUnwrap(TcfFixture.json("tcf/cases.json") as? [[String: Any]])
        var exercised: [String] = []
        for item in cases where item["platformKind"] as? String == "tv" && item["cmpId"] as? Int == 4095 {
            let id = try XCTUnwrap(item["id"] as? String)
            let gvlName = try XCTUnwrap(item["gvl"] as? String, id)
            // Same pending rule as the phone replay: a missing snapshot is reported, never passed.
            guard TcfFixture.exists("tcf/" + gvlName) else {
                print("TvCorpusLifecycleTests: skipped \(id) (pending snapshot: \(gvlName) not generated, #2293)")
                continue
            }
            let expected = try XCTUnwrap(item["expect"] as? [String: Any], "Generate reference corpus first: \(id)")
            let defaults = UserDefaults.standard
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("IABTCF_") || key == Self.gpp {
                defaults.removeObject(forKey: key)
            }
            var journal: String?
            for (key, value) in item["publicKeys"] as? [String: Any] ?? [:] { defaults.set(value, forKey: key) }
            let store = UserDefaultsInAppKeyStore(defaults: defaults, tv: true,
                readJournal: { journal.map { .readable($0) } ?? .absent }, writeJournal: { journal = $0 })
            let lifecycle = TcfLifecycle(store, codec: codec, identity: { 4095 }, tv: true)
            let config = try XCTUnwrap(TcfConfig.parse(TcfFixture.read("tcf/" + XCTUnwrap(item["config"] as? String, id))), id)
            let gvl = try Gvl.parse(TcfFixture.read("tcf/" + gvlName))
            let now = try XCTUnwrap((item["now"] as? NSNumber)?.int64Value)
            let language = try XCTUnwrap(item["language"] as? String)
            _ = lifecycle.refresh(config, gvl, now: now, fetchedAt: now, latest: gvl.version)
            for action in try XCTUnwrap(item["actions"] as? [[String: Any]]) {
                switch try XCTUnwrap(action["kind"] as? String) {
                case "launch": _ = lifecycle.refresh(config, gvl, now: now, fetchedAt: now, latest: gvl.version)
                case "acceptAll": _ = try lifecycle.act(.acceptAll, now: now, screen: 1, language: language)
                case "rejectAll": _ = try lifecycle.act(.rejectAll, now: now, screen: 1, language: language)
                case let kind: return XCTFail("TV replay does not cover corpus action \(kind) (\(id)); extend it")
                }
            }
            XCTAssertEqual(lifecycle.decision.status.rawValue, expected["state"] as? String, id)
            let keyPlan = try XCTUnwrap(expected["keys"] as? [String: Any])
            let values = try XCTUnwrap(keyPlan["set"] as? [String: Any])
            let actual = try store.readPublic().compactMapValues { $0 }
            XCTAssertEqual(Set(actual.keys), Set(values.keys), id)
            for (key, value) in values {
                if let string = value as? String { XCTAssertEqual(actual[key], .text(string), id + ": " + key) }
                else { XCTAssertEqual(actual[key], .integer(try XCTUnwrap(value as? Int)), id + ": " + key) }
                // The stored type is what a third-party reader of standard defaults sees.
                if value is String { XCTAssertTrue(defaults.object(forKey: key) is String, id + ": " + key) }
            }
            for key in keyPlan["absent"] as? [String] ?? [] { XCTAssertNil(defaults.object(forKey: key), id + ": " + key) }
            exercised.append(id)
        }
        // Both TV rows must actually run: the GPP write (tv-dual) and the foreign GPP removal.
        XCTAssertEqual(Set(exercised), ["tv-dual", "foreign-before-action"])
    }

    /// The phone adapter must keep refusing the TV-only key, so a phone host never writes GPP.
    func testPhoneAdapterStillRejectsTheTvOnlyKey() throws {
        var journal: String? = "{}"
        let phone = UserDefaultsInAppKeyStore(defaults: .standard, tv: false,
            readJournal: { journal.map { .readable($0) } ?? .absent }, writeJournal: { journal = $0 })
        let plan = KeyWritePlan(remove: [], set: [(Self.gpp, .text("x"))])
        XCTAssertThrowsError(try phone.commitPublic(plan))
        XCTAssertNil(UserDefaults.standard.object(forKey: Self.gpp))
        XCTAssertThrowsError(try phone.commitPublic(KeyWritePlan(remove: [Self.gpp], set: [])))
    }
}
#endif
