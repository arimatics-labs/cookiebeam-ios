import Foundation
import XCTest
@testable import CookieBeam
final class TcfAdditionalConsentSnapshotTests: XCTestCase {
    // android: snapshotPreservesSavedAcAndOnlyPublishedNames
    func testSnapshotPreservesSavedAcAndOnlyPublishedNames() async throws {
        let f = try PresentationFixture()
        f.api.body = Fixtures.edit(f.api.body, ["tcf.additionalConsent": ["enabled": true, "providerIds": [42,57],
            "providers": [["id": 42, "name": "Published provider"], ["id": 999, "name": "Out of scope"]]]])
        try f.configure(); await f.binding.refresh()
        _ = try f.binding.act(.acceptAll, screen: 1, language: "en")
        let saved = try XCTUnwrap(f.binding.presentationSnapshot())
        XCTAssertEqual(saved.additionalConsentProviderIds, [42,57])
        XCTAssertEqual(saved.availableAdditionalConsentProviderIds, [42,57])
        XCTAssertEqual(saved.additionalConsentProviderNames, [42: "Published provider"])
        _ = try f.binding.act(.objectAll, screen: 2, language: "en", expectedRevision: saved.revision)
        XCTAssertEqual(f.binding.presentationSnapshot()?.additionalConsentProviderIds, [42,57])
        _ = try f.binding.act(.withdrawAll, screen: 2, language: "en")
        XCTAssertEqual(f.binding.presentationSnapshot()?.additionalConsentProviderIds, [])
        XCTAssertEqual(saved.additionalConsentProviderIds, [42,57])
    }
}
