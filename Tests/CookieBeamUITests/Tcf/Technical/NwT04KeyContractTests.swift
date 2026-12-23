#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT04KeyContractTests: TcfPlatformTest {
    func testTypedDefaultKeysAndAbsentPublisherFields() throws {
        _ = try launch(); let record = try act(.acceptAll)
        let expected = try codec.keys(codec.decode(record.tcString), config: TcfFixture.config(), gvl: TcfFixture.gvl(), tv: false, ac: nil)
        let table = try XCTUnwrap(TcfFixture.json("tcf/iabtcf-keys.v1.json") as? [String: Any])
        for row in try XCTUnwrap(table["keys"] as? [[String: Any]]) {
            let key = try XCTUnwrap(row["key"] as? String)
            if row["absent"] as? Bool == true { XCTAssertNil(UserDefaults.standard.object(forKey: key)); continue }
            if row["platforms"] as? String == "ctv" || key.contains("{ID}") || key == "IABTCF_AddtlConsent" { continue }
            let value = try XCTUnwrap(expected[key], key)
            switch value {
            case let .integer(number):
                let object = try XCTUnwrap(UserDefaults.standard.object(forKey: key) as? NSNumber)
                XCTAssertNotEqual(CFGetTypeID(object), CFBooleanGetTypeID()); XCTAssertEqual(UserDefaults.standard.integer(forKey: key), number)
            case let .text(text): XCTAssertTrue(UserDefaults.standard.object(forKey: key) is String); XCTAssertEqual(UserDefaults.standard.string(forKey: key), text)
            }
        }
        XCTAssertEqual(try publicValues(), expected)
    }
}
#endif
