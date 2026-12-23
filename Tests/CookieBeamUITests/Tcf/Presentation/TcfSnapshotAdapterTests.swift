import Foundation
import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

/// The Foundation snapshot → rendering adapter over the shared contract fixtures.
/// Pure data mapping: runs on every Apple destination and needs no JavaScriptCore.
final class TcfSnapshotAdapterTests: XCTestCase {
    private static func fixture(_ name: String) throws -> String {
        var path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: path.appendingPathComponent("sdks/contract/fixtures/tcf").path) {
            guard path.path != "/" else { throw CocoaError(.fileNoSuchFile) }
            path.deleteLastPathComponent()
        }
        return try String(contentsOf: path.appendingPathComponent("sdks/contract/fixtures/tcf/" + name), encoding: .utf8)
    }
    private func snapshot(config name: String = "validation-staging", gvl gvlName: String = "synthetic-v100",
                          edit: (inout [String: Any]) -> Void = { _ in }, tcData: TcData? = nil) throws -> TcfPresentationSnapshot {
        let config = try XCTUnwrap(TcfConfig.parse(Self.fixture("configs/" + name + ".json")))
        var raw = try Gvl.parse(Self.fixture("gvl/" + gvlName + ".json")).raw
        edit(&raw)
        return try TcfPresentationSnapshot(revision: "r1", config: config, gvl: Gvl(raw: raw), displayLanguage: "en",
                                           tcData: tcData, additionalConsentProviderIds: [])
    }

    /// TCF Policies App. B B(f), 5.0.b (#3640): the Features section carries the GVL's standard Features
    /// text verbatim; `TcfSecondaryLayer` shows it first in that section, with no control on feature rows.
    func testFeaturesCarryTheGvlStandardTextVerbatim() throws {
        let standard = "Synthetic fixture standard text: these means of processing serve the purposes you choose above."
        func withFeatures(_ raw: inout [String: Any]) {
            var vendors = raw["vendors"] as? [String: Any] ?? [:]
            var first = vendors["1"] as? [String: Any] ?? [:]
            first["features"] = [1, 2]
            vendors["1"] = first
            raw["vendors"] = vendors
        }
        let shown = try TcfPresentation(snapshot: snapshot(edit: { raw in
            withFeatures(&raw)
            raw["standardTexts"] = ["features": standard]
        }), privacyChoicesLocation: "Settings")
        XCTAssertEqual(shown.features.map(\.id), [1, 2])
        XCTAssertEqual(shown.featuresStandardText, standard)

        let missing = try TcfPresentation(snapshot: snapshot(edit: withFeatures), privacyChoicesLocation: "Settings")
        XCTAssertEqual(missing.features.map(\.id), [1, 2])
        XCTAssertNil(missing.featuresStandardText)

        let blank = try TcfPresentation(snapshot: snapshot(edit: { raw in
            withFeatures(&raw)
            raw["standardTexts"] = ["features": "  "]
        }), privacyChoicesLocation: "Settings")
        XCTAssertNil(blank.featuresStandardText)
    }

    func testRowsComeFromSharedLayerModelAndOfficialTexts() throws {
        let source = try snapshot()
        let layer = source.layer
        let presentation = try TcfPresentation(snapshot: source, privacyChoicesLocation: "Settings")
        XCTAssertEqual(presentation.revision, "r1")
        XCTAssertEqual(presentation.vendorCount, layer.vendorCount)
        XCTAssertEqual(presentation.vendors.map(\.id), layer.vendorIds)
        XCTAssertEqual(presentation.vendors.map(\.id), [1, 2, 3, 5])
        XCTAssertEqual(presentation.purposes.map(\.id), layer.purposeIds)
        for row in presentation.purposes {
            XCTAssertEqual(row.consentVendors, (layer.consentVendors[row.id] ?? []).sorted())
            XCTAssertEqual(row.liVendors, (layer.legitimateInterestVendors[row.id] ?? []).sorted())
        }
        XCTAssertEqual(presentation.eligibleLiPurposes, Set(layer.legitimateInterestVendors.keys))
        XCTAssertEqual(presentation.eligibleLiVendors, Set(layer.legitimateInterestVendors.values.flatMap { $0 }))
        XCTAssertEqual(presentation.specialFeatures.map(\.id), layer.specialFeatureIds)
        XCTAssertEqual(presentation.specialPurposes.map(\.id), layer.specialPurposeIds)
        // Stacks first, then uncovered purposes/features (tcf-layer1.ts selection).
        let stacks = LayerModels.stacks(source.gvl, layer)
        XCTAssertEqual(presentation.initialTexts.filter { $0.kind == .stack }.map(\.text.id), stacks.stackIds)
        XCTAssertEqual(presentation.initialTexts.filter { $0.kind == .purpose }.map(\.text.id), stacks.purposeIds)
        XCTAssertEqual(Set(presentation.initialTexts.map(\.id)).count, presentation.initialTexts.count)
        // Official names and descriptions are verbatim.
        let purposes = try XCTUnwrap(source.gvl.raw["purposes"] as? [String: [String: Any]])
        for row in presentation.purposes {
            XCTAssertEqual(row.text.name, purposes[String(row.id)]?["name"] as? String)
            XCTAssertEqual(row.text.description, purposes[String(row.id)]?["description"] as? String)
        }
        XCTAssertNil(presentation.savedChoices)
    }

    func testVendorDetailsAndLinksArePresentForEveryVendor() throws {
        let presentation = try TcfPresentation(snapshot: snapshot(), privacyChoicesLocation: "Settings")
        let expected = ["purposes", "specialPurposes", "features", "specialFeatures", "legalBases", "retention",
                        "dataCategories", "storageDuration", "nonCookieAccess"]
        for vendor in presentation.vendors { XCTAssertEqual(vendor.details.map(\.id), expected, "vendor \(vendor.id)") }
        let first = try XCTUnwrap(presentation.vendors.first { $0.id == 1 })
        XCTAssertEqual(first.privacyURL?.absoluteString, "https://vendor-1.example/privacy")
        XCTAssertEqual(first.storageURL?.absoluteString, "https://vendor-1.example/storage.json")
        // LI claim links only for vendors that actually rely on legitimate interest.
        for vendor in presentation.vendors where vendor.liPurposes.isEmpty { XCTAssertNil(vendor.legitimateInterestURL) }
    }

    func testSavedChoicesComeFromCurrentTcDataOnly() throws {
        let data = TcData(tcString: "x", gdprApplies: true, purposeConsents: [1], purposeLegitimateInterests: [2],
                          vendorConsents: [1], vendorLegitimateInterests: [2], specialFeatureOptins: [1], disclosedVendors: [1, 2])
        let presentation = try TcfPresentation(snapshot: snapshot(tcData: data), privacyChoicesLocation: "Settings")
        let saved = try XCTUnwrap(presentation.savedChoices)
        XCTAssertEqual(saved.purposeConsents, [1]); XCTAssertEqual(saved.vendorLegitimateInterests, [2])
        XCTAssertEqual(saved.disclosedVendors, [1, 2])
    }

    func testStorageDisclosureListsGppOnlyOnTv() throws {
        let phone = try TcfPresentation(snapshot: snapshot(), privacyChoicesLocation: "Settings")
        let tv = try TcfPresentation(snapshot: snapshot(), privacyChoicesLocation: "Settings", tv: true)
        XCTAssertTrue(phone.storageKeys.contains("IABTCF_TCString"))
        XCTAssertFalse(phone.storageKeys.contains("IABGPP_2_TCString"))
        XCTAssertTrue(tv.storageKeys.contains("IABGPP_2_TCString"))
    }

    func testMissingOfficialTextFailsClosed() throws {
        let source = try snapshot(edit: { raw in
            var purposes = raw["purposes"] as? [String: Any] ?? [:]; purposes.removeValue(forKey: "1"); raw["purposes"] = purposes
        })
        XCTAssertThrowsError(try TcfPresentation(snapshot: source, privacyChoicesLocation: "Settings"))
    }

    func testPlaceholderCopyNeverReachesTheScreen() throws {
        let presentation = try TcfPresentation(snapshot: snapshot(), privacyChoicesLocation: "Settings")
        for key in ["title", "acceptAll", "rejectAllLabel", "legalBases", "retention"] {
            XCTAssertFalse(presentation.text(key).contains("TODO("), key)
        }
        XCTAssertEqual(presentation.counted("days", 30), "30 days")
    }

    /// #3971: the first layer's special purposes line reads the served, translated
    /// `tcfLayer1.specialPurposesNotice`, and its fallback is never the pre-TCF 2.4 sentence.
    func testFirstLayerSpecialPurposesNoticeReadsTheServedKey() throws {
        let retired = "Partners use your data for special purposes without your consent. You cannot object to these purposes."
        XCTAssertEqual(TcfCopy.served["specialPurposesNotice"], "tcfLayer1.specialPurposesNotice")
        XCTAssertNotEqual(TcfCopy.text("specialPurposesNotice", copy: [:]), retired)
        let served = "Einige Partner verwenden Ihre Daten ohne Ihre Einwilligung für diese Zwecke:"
        XCTAssertEqual(TcfCopy.text("specialPurposesNotice", copy: ["tcfLayer1.specialPurposesNotice": served]), served)
        var presentation = try TcfPresentation(snapshot: snapshot(), privacyChoicesLocation: "Settings")
        presentation.copy["tcfLayer1.specialPurposesNotice"] = served
        XCTAssertEqual(presentation.text("specialPurposesNotice"), served)
    }

    func testNativeCopyPrefersServerValueAndFillsPlaceholders() throws {
        var presentation = try TcfPresentation(snapshot: snapshot(), privacyChoicesLocation: nil)
        XCTAssertEqual(presentation.privacyChoicesLocation, "Settings → Privacy choices")
        XCTAssertEqual(presentation.text("tcf.native.manageOptions"), "Manage options")
        let disclosure = presentation.storageDisclosure
        XCTAssertFalse(disclosure.contains("{days}") || disclosure.contains("{keys}"))
        XCTAssertTrue(disclosure.contains("IABTCF_TCString"))
        XCTAssertTrue(disclosure.hasSuffix(": " + presentation.storageKeys.joined(separator: ", ") + "."))
        presentation.copy["tcf.native.manageOptions"] = "Optionen verwalten"
        presentation.copy["tcf.native.scopeNotice"] = "DRAFT-COPY: old"
        XCTAssertEqual(presentation.text("tcf.native.manageOptions"), "Optionen verwalten")
        XCTAssertEqual(presentation.text("tcf.native.scopeNotice"), "Your choices apply to this app.")
        for key in TcfCopy.fallback.keys where key.hasPrefix("tcf.native.") {
            XCTAssertFalse(presentation.text(key).contains("DRAFT-COPY"), key)
        }
        // The exact native fallback set: the 10 writer-final keys plus withdrawalOnly
        // (its English fallback stays until its translation lands).
        XCTAssertEqual(Set(TcfCopy.fallback.keys.filter { $0.hasPrefix("tcf.native.") }), [
            "tcf.native.scopeNotice", "tcf.native.withdrawalLocation", "tcf.native.storageDisclosure",
            "tcf.native.notReady", "tcf.native.privacyChoicesLocation", "tcf.native.manageOptions",
            "tcf.native.tv.qrUnavailable", "tcf.native.tv.nextVendors", "tcf.native.tv.previousVendors",
            "tcf.native.tv.reloadChoices", "tcf.native.withdrawalOnly",
        ])
        XCTAssertEqual(
            presentation.text("tcf.native.withdrawalOnly"),
            "Your choices cannot be shown while this device is offline. You can still withdraw your consent to all partners now."
        )
        XCTAssertEqual(TcfPresentation.text("tcf.native.withdrawalOnly", in: [:]), TcfCopy.text("tcf.native.withdrawalOnly", copy: [:]))
    }
}
