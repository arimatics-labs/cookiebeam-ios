#if canImport(JavaScriptCore)
import Foundation
import XCTest
@testable import CookieBeam

final class CorpusLifecycleTests: TcfPlatformTest {
    /// Replays every phone case supported by the isolated 4095 test engine.
    /// Real identity boundaries have separate NwT05 tests, never runtime overrides.
    func testAllTestIdentityPhoneCasesThroughActualStandardDefaults() throws {
        let cases = try XCTUnwrap(TcfFixture.json("tcf/cases.json") as? [[String: Any]])
        var exercised = 0; var seen = Set<String>(); var pending: [String] = []
        for item in cases where item["platformKind"] as? String == "phone" && (item["cmpId"] as? Int == 4095 || item["cmpId"] is NSNull) {
            let id = try XCTUnwrap(item["id"] as? String)
            // Same rule as the web corpus test and Android (`Fixtures.assumeSnapshot`): a row whose GVL
            // snapshot is not generated yet is reported as pending, never passed and never substituted.
            // A row whose snapshot exists must carry its expectations.
            let gvlName = try XCTUnwrap(item["gvl"] as? String, id)
            guard TcfFixture.exists("tcf/" + gvlName) else {
                pending.append(id)
                XCTContext.runActivity(named: "Skipped \(id): pending snapshot: \(gvlName) not generated, #2293") { _ in }
                print("CorpusLifecycleTests: skipped \(id) (pending snapshot: \(gvlName) not generated, #2293)")
                continue
            }
            let expected = try XCTUnwrap(item["expect"] as? [String: Any], "Generate reference corpus first: \(id)")
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("IABTCF_") { UserDefaults.standard.removeObject(forKey: key) }
            journal = nil; unreadable = false; failJournal = false
            for (key, value) in item["publicKeys"] as? [String: Any] ?? [:] { UserDefaults.standard.set(value, forKey: key) }
            unreadable = item["privateReadable"] as? Bool == false
            let identity = item["cmpId"] as? Int
            lifecycle = TcfLifecycle(store, codec: codec, identity: { identity })
            var raw = try XCTUnwrap(TcfFixture.json("tcf/" + XCTUnwrap(item["config"] as? String)) as? [String: Any])
            for (key, value) in item["configOverrides"] as? [String: Any] ?? [:] { raw[key] = value }
            let gvl = try Gvl.parse(TcfFixture.read("tcf/" + gvlName))
            var now = try XCTUnwrap((item["now"] as? NSNumber)?.int64Value)
            let language = try XCTUnwrap(item["language"] as? String)
            func configuration() throws -> TcfConfig { try XCTUnwrap(TcfConfig.parse(String(decoding: JSONSerialization.data(withJSONObject: raw), as: UTF8.self))) }
            _ = lifecycle.refresh(try configuration(), gvl, now: now, fetchedAt: now, latest: gvl.version)
            let encodings = expected["encodings"] as? [[String: Any]] ?? []
            var encoded = 0
            for action in try XCTUnwrap(item["actions"] as? [[String: Any]]) {
                let kind = try XCTUnwrap(action["kind"] as? String)
                now = (action["now"] as? NSNumber)?.int64Value ?? now
                if kind == "gdprApplies" { raw["gdprApplies"] = action["value"] as? Bool == true }
                if kind == "launch" || kind == "gdprApplies" {
                    _ = lifecycle.refresh(try configuration(), gvl, now: now, fetchedAt: now, latest: gvl.version); continue
                }
                if kind == "reopenClose" { continue }
                guard lifecycle.decision.status == .current || lifecycle.decision.status == .awaitingAction else { continue }
                let command: TcfAction
                switch kind {
                case "acceptAll": command = .acceptAll
                case "rejectAll": command = .rejectAll
                case "withdrawAll": command = .withdrawAll
                case "objectAll": command = .objectAll
                case "save":
                    let layer = LayerModels.initial(try configuration(), gvl)
                    let prior = try lifecycle.record.map { try codec.decode($0.tcString).choices } ?? TcfChoices(
                        purposeLegitimateInterests: Set(layer.legitimateInterestVendors.keys),
                        vendorLegitimateInterests: Set(layer.legitimateInterestVendors.values.flatMap { $0 }))
                    var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prior)) as? [String: Any])
                    for (key, value) in action["choices"] as? [String: Any] ?? [:] { fields[key] = value }
                    command = .save(try JSONDecoder().decode(TcfChoices.self, from: JSONSerialization.data(withJSONObject: fields)), atpConsents: Set(action["atpConsents"] as? [Int] ?? []))
                default: return XCTFail("Unknown corpus action \(kind)")
                }
                let record = try lifecycle.act(command, now: now, screen: kind == "acceptAll" || kind == "rejectAll" ? 1 : 2, language: language)
                XCTAssertLessThan(encoded, encodings.count, id)
                if encoded < encodings.count {
                    XCTAssertEqual(record.tcString, encodings[encoded]["tcString"] as? String, id)
                    XCTAssertEqual(record.addtlConsent, encodings[encoded]["addtlConsent"] as? String, id)
                }
                encoded += 1
            }
            XCTAssertEqual(encoded, encodings.count, id)
            XCTAssertEqual(lifecycle.decision.status.rawValue, expected["state"] as? String, id)
            let keyPlan = try XCTUnwrap(expected["keys"] as? [String: Any])
            let values = try XCTUnwrap(keyPlan["set"] as? [String: Any])
            let actual = try publicValues()
            XCTAssertEqual(Set(actual.keys), Set(values.keys), id)
            for (key, value) in values {
                seen.insert(key)
                if let string = value as? String { XCTAssertEqual(actual[key], .text(string), id + ": " + key) }
                else { XCTAssertEqual(actual[key], .integer(try XCTUnwrap(value as? Int)), id + ": " + key) }
            }
            for key in keyPlan["absent"] as? [String] ?? [] { XCTAssertNil(UserDefaults.standard.object(forKey: key), id + ": " + key) }
            exercised += 1
        }
        XCTAssertGreaterThan(exercised, 10)
        if !pending.isEmpty { print("CorpusLifecycleTests: exercised \(exercised) rows, pending snapshots: \(pending.joined(separator: ", "))") }
        XCTAssertTrue(seen.contains("IABTCF_AddtlConsent"))
        XCTAssertTrue(seen.contains { $0.hasPrefix("IABTCF_PublisherRestrictions") })
    }
}
#endif
