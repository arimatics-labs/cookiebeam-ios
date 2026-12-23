#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
final class TcfEngineConformanceTests: XCTestCase {
    // ios-only: system engine decode corpus; Android counterpart DecodeCasesTest
    func testSharedDecodeCorpus() throws {
        let engine = try TcfEngine()
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Fixtures.read("tcf/decode-cases.json").utf8)) as? [[String: Any]])
        for c in cases {
            let tc = try XCTUnwrap(c["tcString"] as? String, "Generate decode corpus first")
            let expected = try XCTUnwrap(c["expect"] as? NSDictionary)
            XCTAssertEqual(try engine.decode(tc) as NSDictionary, expected)
        }
    }

    // ios-only: engine
    func testDecodesCorpusWithSystemEngine() throws {
        let engine = try TcfEngine()
        let data = Data(Fixtures.read("tcf/cases.json").utf8)
        let cases = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        var count = 0
        for entry in cases {
            guard let expected = entry["expect"] as? [String: Any], let tc = expected["tcString"] as? String else { continue }
            let decoded = try engine.decode(tc)
            XCTAssertNotNil(decoded["cmpId"])
            count += 1
        }
        XCTAssertGreaterThan(count, 0, "Generate corpus in cloud gate first")
    }
}
#endif
