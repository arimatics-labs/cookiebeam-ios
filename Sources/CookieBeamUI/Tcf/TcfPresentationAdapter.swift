import Foundation
import CookieBeam

/// Foundation snapshot → rendering rows. Vendor selection, legal bases, restrictions and
/// counts come from `LayerModels` over the snapshot's own active GVL; official GVL names,
/// descriptions and illustrations are copied verbatim. Nothing here fetches, decides
/// eligibility or synthesizes consent. A missing official text fails closed (no layer).
extension TcfPresentation {
    enum AdapterFailure: Error { case missingOfficialText(String, Int) }

    /// Keys this consent tool may write to standard defaults (C1 key table). GPP is TV-only.
    static func disclosedStorageKeys(tv: Bool) -> [String] {
        let integers = ["CmpSdkID", "CmpSdkVersion", "gdprApplies", "PolicyVersion", "PurposeOneTreatment", "UseNonStandardTexts"]
        let strings = ["PublisherCC", "TCString", "VendorConsents", "VendorLegitimateInterests", "DisclosedVendors",
                       "PurposeConsents", "PurposeLegitimateInterests", "SpecialFeaturesOptIns", "AddtlConsent"]
        return (integers + strings).map { "IABTCF_" + $0 } + ["IABTCF_PublisherRestrictions{1-11}"] + (tv ? ["IABGPP_2_TCString"] : [])
    }

    init(snapshot: TcfPresentationSnapshot, privacyChoicesLocation: String?, privacyPolicyURL: URL? = nil, tv: Bool = false) throws {
        let config = snapshot.config
        let gvl = snapshot.gvl
        let layer = LayerModels.initial(config, gvl)
        func official(_ key: String) throws -> [Int: TcfStandardText] {
            let rows = try TcfStandardTextReader.read(gvl.raw[key] as? [String: Any] ?? [:])
            return Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        func pick(_ table: [Int: TcfStandardText], _ ids: [Int], _ kind: String) throws -> [TcfStandardText] {
            try ids.map { id in
                guard let text = table[id] else { throw AdapterFailure.missingOfficialText(kind, id) }
                return text
            }
        }
        let purposeTexts = try official("purposes")
        let specialPurposeTexts = try official("specialPurposes")
        let featureTexts = try official("features")
        let specialFeatureTexts = try official("specialFeatures")
        let stackTexts = try official("stacks")
        let dataCategoryTexts = try official("dataCategories")

        let vendorsRaw = layer.vendorIds.compactMap { id in gvl.vendors[String(id)].map { (id, $0) } }
        let featureIds = Set(vendorsRaw.flatMap { $0.1["features"] as? [Int] ?? [] }).sorted()

        // Initial layer: greedy stacks first (tcf-layer1.ts), then uncovered purposes and features.
        let stacks = LayerModels.stacks(gvl, layer)
        var initial: [TcfInitialText] = []
        initial += try pick(stackTexts, stacks.stackIds, "stacks").map { .init(kind: .stack, text: $0) }
        initial += try pick(purposeTexts, stacks.purposeIds, "purposes").map { .init(kind: .purpose, text: $0) }
        initial += try pick(specialFeatureTexts, stacks.specialFeatureIds, "specialFeatures").map { .init(kind: .specialFeature, text: $0) }
        initial += try pick(specialPurposeTexts, layer.specialPurposeIds, "specialPurposes").map { .init(kind: .specialPurpose, text: $0) }

        let purposeRows = try layer.purposeIds.map { id -> TcfPurposeRow in
            guard let text = purposeTexts[id] else { throw AdapterFailure.missingOfficialText("purposes", id) }
            return TcfPurposeRow(text: text, consentVendors: (layer.consentVendors[id] ?? []).sorted(),
                                 liVendors: (layer.legitimateInterestVendors[id] ?? []).sorted())
        }

        // Published framing copy; `text(_:)` drops TODO/DRAFT values and falls back.
        let copy = (config.raw["copy"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        // The host's own settings route wins; else the served copy, in the visitor's language.
        let location = privacyChoicesLocation ?? Self.text("tcf.native.privacyChoicesLocation", in: copy)
        var draft = TcfPresentation(revision: snapshot.revision, displayLanguage: snapshot.displayLanguage,
            vendorCount: layer.vendorCount, lifetimeDays: config.lifetimeDays, privacyChoicesLocation: location)
        draft.copy = copy

        let links = Dictionary(LayerModels.links(config, gvl, language: snapshot.displayLanguage).map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        func url(_ text: String?) -> URL? { text.flatMap(URL.init(string:)) }
        func names(_ ids: [Int], _ table: [Int: TcfStandardText]) -> String {
            let values = ids.sorted().compactMap { table[$0]?.name }
            return values.isEmpty ? draft.text("none") : values.joined(separator: "\n")
        }
        draft.vendors = vendorsRaw.map { id, raw in
            let consent = layer.purposeIds.filter { layer.consentVendors[$0]?.contains(id) == true }
            let interest = layer.purposeIds.filter { layer.legitimateInterestVendors[$0]?.contains(id) == true }
            let retention = (raw["dataRetention"] as? [String: Any])?["stdRetention"] as? Int
            let maxAge = raw["cookieMaxAgeSeconds"] as? Int
            let usesCookies = raw["usesCookies"] as? Bool == true
            let legal = [consent.isEmpty ? nil : draft.text("consent") + ": " + names(consent, purposeTexts),
                         interest.isEmpty ? nil : draft.text("legitimateInterest") + ": " + names(interest, purposeTexts)]
                .compactMap { $0 }
            let details = [
                TcfDetail(id: "purposes", label: draft.text("purposes"), value: names(consent + interest, purposeTexts)),
                TcfDetail(id: "specialPurposes", label: draft.text("specialPurposes"), value: names(raw["specialPurposes"] as? [Int] ?? [], specialPurposeTexts)),
                TcfDetail(id: "features", label: draft.text("features"), value: names(raw["features"] as? [Int] ?? [], featureTexts)),
                TcfDetail(id: "specialFeatures", label: draft.text("specialFeatures"), value: names(raw["specialFeatures"] as? [Int] ?? [], specialFeatureTexts)),
                TcfDetail(id: "legalBases", label: draft.text("legalBases"), value: legal.isEmpty ? draft.text("none") : legal.joined(separator: "\n")),
                TcfDetail(id: "retention", label: draft.text("retention"),
                          value: retention.map { draft.counted("days", $0) } ?? draft.text("none")),
                TcfDetail(id: "dataCategories", label: draft.text("dataCategories"), value: names(raw["dataDeclaration"] as? [Int] ?? [], dataCategoryTexts)),
                TcfDetail(id: "storageDuration", label: draft.text("storageDuration"),
                          value: usesCookies ? (maxAge.map { draft.counted("seconds", $0) } ?? draft.text("none")) : draft.text("no")),
                TcfDetail(id: "nonCookieAccess", label: draft.text("nonCookieAccess"),
                          value: draft.text(raw["usesNonCookieAccess"] as? Bool == true ? "yes" : "no")),
            ]
            return TcfVendorRow(id: id, name: raw["name"] as? String ?? String(id), consentPurposes: consent, liPurposes: interest,
                details: details, privacyURL: url(links[id]?.privacy), legitimateInterestURL: url(links[id]?.legitimateInterest),
                storageURL: url(links[id]?.storage))
        }
        draft.initialTexts = initial
        draft.purposes = purposeRows
        draft.specialFeatures = try pick(specialFeatureTexts, layer.specialFeatureIds, "specialFeatures")
        draft.specialPurposes = try pick(specialPurposeTexts, layer.specialPurposeIds, "specialPurposes")
        draft.features = try pick(featureTexts, featureIds, "features")
        // Verbatim from the device GVL or its official translation (lib/mobile/tcf-device-gvl.ts keeps it).
        if let text = (gvl.raw["standardTexts"] as? [String: Any])?["features"] as? String,
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draft.featuresStandardText = text
        }
        draft.nonTcfVendors = (config.raw["nonTcfVendors"] as? [[String: Any]] ?? []).enumerated().compactMap { index, raw in
            guard let name = raw["name"] as? String else { return nil }
            return TcfOtherVendor(id: index, name: name, description: raw["description"] as? String ?? "",
                                  policyURL: url(raw["privacyPolicyUrl"] as? String))
        }
        // Only providers the published config names; no synthesized display names.
        draft.additionalProviders = snapshot.availableAdditionalConsentProviderIds.sorted().compactMap { id in
            snapshot.additionalConsentProviderNames[id].map { TcfOtherVendor(id: id, name: $0, description: "") }
        }
        draft.storageKeys = Self.disclosedStorageKeys(tv: tv)
        if let data = snapshot.tcData, data.tcString != nil {
            draft.savedChoices = TcfChoices(purposeConsents: data.purposeConsents, purposeLegitimateInterests: data.purposeLegitimateInterests,
                vendorConsents: data.vendorConsents, vendorLegitimateInterests: data.vendorLegitimateInterests,
                specialFeatureOptins: data.specialFeatureOptins, disclosedVendors: data.disclosedVendors)
        }
        draft.savedAtpConsents = snapshot.additionalConsentProviderIds
        draft.eligibleLiPurposes = Set(layer.legitimateInterestVendors.keys)
        draft.eligibleLiVendors = Set(layer.legitimateInterestVendors.values.flatMap { $0 })
        draft.privacyURL = privacyPolicyURL
        self = draft
    }
}
