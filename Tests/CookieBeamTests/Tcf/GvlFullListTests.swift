import Foundation
import XCTest
@testable import CookieBeam

/// The published list has over 1,000 vendors, and the layer models read `vendors` once per vendor.
/// When that accessor re-cast the whole map on every read, one presentation took seconds on the
/// main thread and the sample app froze under the real validation banner (Mac run 47321530568).
final class GvlFullListTests: XCTestCase {
    private func list(_ count: Int) throws -> String {
        var vendors: [String: Any] = [:]
        for id in 1...count {
            vendors[String(id)] = ["id": id, "name": "Vendor \(id)", "purposes": [1, 2], "legIntPurposes": [7],
                                   "urls": [["langId": "en", "privacy": "https://example.com/\(id)"]]] as [String: Any]
        }
        let raw: [String: Any] = ["vendorListVersion": 188, "tcfPolicyVersion": 5, "vendors": vendors]
        return String(decoding: try JSONSerialization.data(withJSONObject: raw), as: UTF8.self)
    }

    func testReadingEveryVendorOfAFullListStaysFast() throws {
        let gvl = try Gvl.parse(try list(6000))
        let started = Date()
        var named = 0
        for id in 1...6000 where gvl.vendors[String(id)]?["name"] is String { named += 1 }
        XCTAssertEqual(named, 6000)
        // Generous on purpose: one cast of the map takes milliseconds, 6,000 of them took several seconds.
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0)
    }

    func testParsedListKeepsItsSourceTextForSnapshots() throws {
        let text = try list(5)
        XCTAssertEqual(try Gvl.parse(text).source, text)
        XCTAssertNil(Gvl(raw: try Gvl.parse(text).raw).source)
    }
}
