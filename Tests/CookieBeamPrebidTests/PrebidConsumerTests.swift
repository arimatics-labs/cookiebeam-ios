#if canImport(UIKit) && canImport(PrebidMobile) && canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import XCTest
@testable import CookieBeam

/// Run serially in an isolated test host: Prebid reads UserDefaults.standard.
final class PrebidConsumerTests: XCTestCase {
    func testAcceptRejectAndCustomThroughPublicConsumer() throws {
        let defaults = UserDefaults.standard
        let saved = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("IABTCF_") }
        defer {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("IABTCF_") { defaults.removeObject(forKey: key) }
            for (key, value) in saved { defaults.set(value, forKey: key) }
        }
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appendingPathComponent("sdks/contract/fixtures/tcf").path) {
            guard root.path != "/" else { throw CocoaError(.fileNoSuchFile) }; root.deleteLastPathComponent()
        }
        let context = try XCTUnwrap(JSContext())
        let engine = ProcessInfo.processInfo.environment["CB_TCF_TEST_ENGINE_PATH"] ?? root.appendingPathComponent(".tmp/tcf/apple-engine-test.js").path
        context.evaluateScript(try String(contentsOfFile: engine, encoding: .utf8))
        XCTAssertNil(context.exception)
        let gvl = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("sdks/contract/fixtures/tcf/gvl/synthetic-v100.json")))
        let cases: [(String, [Int], [Int], Bool)] = [
            ("accept", [1, 2, 3, 4, 7, 8, 9, 10, 11], [1, 2, 3, 5], true),
            ("reject", [], [], false), ("custom", [1, 2], [1], true)
        ]
        var journal = "{}"
        let store = UserDefaultsInAppKeyStore(defaults: defaults, readJournal: { .readable(journal) }, writeJournal: { journal = $0 })
        for (name, purposes, vendors, deviceAccess) in cases {
            let choices: [String: Any] = ["purposeConsents": purposes, "vendorConsents": vendors,
                "purposeLegitimateInterests": [], "vendorLegitimateInterests": [], "specialFeatureOptins": [], "disclosedVendors": [1, 2, 3, 5]]
            let input: [String: Any] = ["gvl": gvl, "now": 1609459200000 as Int64, "language": "en",
                "publisherCountryCode": "DE", "consentScreen": 1, "platformKind": "phone", "choices": choices, "publisherRestrictions": []]
            let result = context.objectForKeyedSubscript("CookieBeamTcfEngine")?.invokeMethod("encode", withArguments: [input])
            XCTAssertNil(context.exception, name)
            let tc = try XCTUnwrap(result?.toDictionary()?["tcString"] as? String)
            let restored = context.objectForKeyedSubscript("CookieBeamTcfEngine")?.invokeMethod("restore", withArguments: [["tcString": tc, "platformKind": "phone", "purposeCount": 11, "specialFeatureCount": 2]])
            let values = try XCTUnwrap(restored?.toDictionary()?["set"] as? [String: Any])
            let keys: [String: TcfValue] = try values.mapValues { value in
                if let string = value as? String { return .text(string) }
                return .integer(try XCTUnwrap(value as? Int))
            }
            try store.commitPublic(KeyWritePlan.make(Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("IABTCF_") }), keys))
            XCTAssertEqual(PrebidReader.gdprApplies, true, name)
            XCTAssertEqual(PrebidReader.tcString, tc, name)
            XCTAssertEqual(PrebidReader.purposeConsents, defaults.string(forKey: "IABTCF_PurposeConsents"), name)
            XCTAssertEqual(PrebidReader.deviceAccess, deviceAccess, name)
        }
    }
}
#endif
