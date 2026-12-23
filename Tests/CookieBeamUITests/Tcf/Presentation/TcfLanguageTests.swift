#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

final class TcfLanguageTests: TcfPlatformTest {
    func testEveryFullGermanStandardTextIsCopiedVerbatim() throws {
        // Same rule as the layer corpus and Android's TcfLanguageTest: no CookieBeam endpoint serves the
        // official German GVL yet (#2293), so an absent snapshot is reported as skipped, never as passed.
        // scripts/evidence.sh accepts exactly this skip, and only while the file is absent.
        if !TcfFixture.exists("tcf/gvl/full-snapshot-de.json") {
            throw XCTSkip("pending snapshot (#2293): gvl/full-snapshot-de.json not generated")
        }
        let gvl = try TcfFixture.gvl("full-snapshot-de")
        for key in ["purposes", "specialPurposes", "features", "specialFeatures", "stacks", "dataCategories"] {
            let raw = try XCTUnwrap(gvl.raw[key] as? [String: Any], key)
            // Data categories have names only; they are preserved in vendor-detail metadata.
            if key == "dataCategories" { continue }
            let values = try TcfStandardTextReader.read(raw)
            XCTAssertEqual(values.count, raw.count)
            for value in values {
                let official = try XCTUnwrap(raw[String(value.id)] as? [String: Any])
                XCTAssertEqual(value.name, official["name"] as? String)
                XCTAssertEqual(value.description, official["description"] as? String)
                XCTAssertEqual(value.illustrations, official["illustrations"] as? [String] ?? [])
            }
        }
        XCTAssertEqual((gvl.raw["purposes"] as? [String: [String: Any]])?["1"]?["name"] as? String,
            "Speichern von oder Zugriff auf Informationen auf einem Endgerät")
    }
    func testEncoderUsesResolvedDisplayLanguageForGermanAndEnglishFallback() throws {
        for language in ["de", "en"] {
            try lifecycle.clear(); try launch()
            let record = try lifecycle.act(.rejectAll, now: TcfFixture.now, screen: 2, language: language)
            XCTAssertEqual(try codec.call("decode", record.tcString)["consentLanguage"] as? String, language.uppercased())
        }
    }
    func testMalformedOfficialTextsNeverBecomeDraftFramingCopy() {
        XCTAssertThrowsError(try TcfStandardTextReader.read(["1": ["name": "missing description"]]))
    }
}
#endif
