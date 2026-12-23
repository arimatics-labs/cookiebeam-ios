#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

@MainActor
final class TcfLayerRenderingTests: XCTestCase {
    func testEqualNumericIdsAcrossGvlKindsRemainDistinctNativeRows() {
        let text = TcfStandardText(id: 1, name: "Official name", description: "Official description")
        let rows = [TcfInitialText(kind: .stack, text: text), .init(kind: .purpose, text: text),
                    .init(kind: .specialFeature, text: text), .init(kind: .specialPurpose, text: text)]
        XCTAssertEqual(Set(rows.map(\.id)).count, 4)
    }
    func testInclusiveCountsAndStandardTextsUseSharedLayerOutput() throws {
        let config = try TcfFixture.config("with-non-tcf")
        let gvl = try TcfFixture.gvl("links-v100")
        let layer = LayerModels.initial(config, gvl)
        var snapshot = TcfPresentation(revision: "test", displayLanguage: "de", vendorCount: layer.vendorCount,
            lifetimeDays: config.lifetimeDays, privacyChoicesLocation: "Settings")
        XCTAssertEqual(layer.vendorCount, layer.vendorIds.count + (config.raw["nonTcfVendors"] as? [Any] ?? []).count)
        XCTAssertTrue(snapshot.counted("vendorCountText", snapshot.vendorCount).contains(String(layer.vendorCount)))
        let raw = try XCTUnwrap(gvl.raw["purposes"] as? [String: Any])
        let texts = try TcfStandardTextReader.read(raw)
        snapshot.initialTexts = texts.filter { layer.purposeIds.contains($0.id) }.map { .init(kind: .purpose, text: $0) }
        for row in snapshot.initialTexts {
            let official = try XCTUnwrap(raw[String(row.text.id)] as? [String: Any])
            XCTAssertEqual(row.text.name, official["name"] as? String)
            XCTAssertEqual(row.text.description, official["description"] as? String)
            XCTAssertEqual(row.text.illustrations, official["illustrations"] as? [String] ?? [])
        }
        snapshot.copy["tcf.native.scopeNotice"] = "TODO(copy):tcf.native.scopeNotice"
        XCTAssertFalse(snapshot.text("tcf.native.scopeNotice").contains("TODO("))
    }
}
#endif
