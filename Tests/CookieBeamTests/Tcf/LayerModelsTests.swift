import Foundation
import XCTest
@testable import CookieBeam
final class LayerModelsTests: XCTestCase {
    // android: sharedLayerCorpus
    func testSharedLayerCorpus() throws {
        let cases = try JSONSerialization.jsonObject(with: Data(Fixtures.read("tcf/layer-models.json").utf8)) as! [[String: Any]]
        // A row whose GVL snapshot is absent (the official German translation is not served by any
        // CookieBeam endpoint yet, #2293) is reported as skipped, never as passed: every present row
        // is still asserted, then the test skips naming the pending rows.
        var pending: [String] = []
        for c in cases {
            if !Fixtures.exists("tcf/" + (c["gvl"] as! String)) { pending.append(c["id"] as! String); continue }
            let expected = try XCTUnwrap(c["expect"] as? [String: Any], "Generate web layer corpus first")
            let config = try XCTUnwrap(TcfConfig.parse(Fixtures.read("tcf/" + (c["config"] as! String))))
            let gvl = try Gvl.parse(Fixtures.read("tcf/" + (c["gvl"] as! String)))
            let layer = LayerModels.initial(config, gvl)
            XCTAssertEqual(expected["vendorIds"] as? [Int], layer.vendorIds)
            XCTAssertEqual(expected["purposeIds"] as? [Int], layer.purposeIds)
            XCTAssertEqual(expected["specialFeatureIds"] as? [Int], layer.specialFeatureIds)
            XCTAssertEqual(expected["specialPurposeIds"] as? [Int], layer.specialPurposeIds)
            XCTAssertEqual(expected["vendorCount"] as? Int, layer.vendorCount)
            XCTAssertEqual(expected["usesLegitimateInterest"] as? Bool, !layer.legitimateInterestVendors.isEmpty)
            for p in expected["purposes"] as! [[String: Any]] {
                let id = p["id"] as! Int
                XCTAssertEqual(p["consent"] as? [Int], layer.consentVendors[id] ?? [])
                XCTAssertEqual(p["legitimateInterest"] as? [Int], layer.legitimateInterestVendors[id] ?? [])
            }
            let links = LayerModels.links(config, gvl, language: c["language"] as? String ?? "en")
            let expectedLinks = try XCTUnwrap(expected["links"] as? [[String: Any]])
            XCTAssertEqual(links.count, expectedLinks.count)
            for (link, expectedLink) in zip(links, expectedLinks) {
                XCTAssertEqual(link.id, expectedLink["id"] as? Int)
                XCTAssertEqual(link.privacy, expectedLink["privacy"] as? String)
                XCTAssertEqual(link.legitimateInterest, expectedLink["legitimateInterest"] as? String)
                XCTAssertEqual(link.storage, expectedLink["storage"] as? String)
            }
            let stacks = LayerModels.stacks(gvl, layer)
            let expectedStacks = try XCTUnwrap(expected["stacks"] as? [String: [Int]])
            XCTAssertEqual(expectedStacks, ["stackIds": stacks.stackIds, "purposeIds": stacks.purposeIds, "specialFeatureIds": stacks.specialFeatureIds])
        }
        if !pending.isEmpty { throw XCTSkip("pending snapshot (#2293): \(pending.joined(separator: ", "))") }
    }

    // android: disclosureCountsOnlyListedVendors
    func testDisclosureCountsOnlyListedVendors() throws {
        let config = TcfConfig.parse(Fixtures.read("tcf/configs/validation-staging.json"))!
        let gvl = try Gvl.parse(Fixtures.read("tcf/gvl/synthetic-v100.json"))
        let layer = LayerModels.initial(config, gvl)
        XCTAssertEqual(layer.vendorIds, [1,2,3,5])
        XCTAssertEqual(layer.legitimateInterestVendors[7], [1,2])
        XCTAssertEqual(layer.consentVendors[1], [1,5])
        XCTAssertEqual(layer.specialFeatureIds, [1])
    }
}
