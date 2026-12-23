import Foundation
package enum TcfValue: Equatable { case integer(Int), text(String) }
package struct KeyWritePlan {
    enum Failure: Error { case invalidKeyType }
    package var remove: Set<String>; package var set: [(String, TcfValue)]
    static func make(_ written: Set<String>, _ next: [String: TcfValue], readable: Bool = true,
                     publicKeys: Set<String> = [], foreign: Bool = false, tv: Bool = false) throws -> KeyWritePlan {
        if !readable { return .init(remove: [], set: []) }
        let integers: Set<String> = ["CmpSdkID", "CmpSdkVersion", "gdprApplies", "PolicyVersion", "PurposeOneTreatment", "UseNonStandardTexts"]
        let strings: Set<String> = ["PublisherCC", "TCString", "VendorConsents", "VendorLegitimateInterests", "DisclosedVendors", "PurposeConsents", "PurposeLegitimateInterests", "SpecialFeaturesOptIns", "AddtlConsent"]
        for (key, value) in next {
            let suffix = String(key.dropFirst(7))
            let integer = key.hasPrefix("IABTCF_") && integers.contains(suffix)
            let text = key.hasPrefix("IABTCF_") && (strings.contains(suffix) || suffix.range(of: "^PublisherRestrictions([1-9]|1[01])$", options: .regularExpression) != nil) || (tv && key == "IABGPP_2_TCString")
            switch value {
            case .integer: if !integer { throw Failure.invalidKeyType }
            case .text: if !text { throw Failure.invalidKeyType }
            }
        }
        let removed = foreign ? Set(publicKeys.filter { $0.hasPrefix("IABTCF_") || (tv && $0 == "IABGPP_2_TCString") }) : written.subtracting(next.keys)
        func rank(_ key: String) -> Int {
            switch key { case "IABTCF_CmpSdkID": return -2; case "IABTCF_CmpSdkVersion": return -1; case "IABGPP_2_TCString": return 1; case "IABTCF_TCString": return 2; default: return 0 }
        }
        return .init(remove: removed, set: next.map { ($0.key, $0.value) }.sorted {
            rank($0.0) == rank($1.0) ? $0.0 < $1.0 : rank($0.0) < rank($1.0)
        })
    }
}

/// Which public keys an explicit clear may remove (owner decision 2026-11-04, option A).
/// - `IABTCF_CmpSdkID` carries one of `ours`: every IAB key is ours, remove them all.
/// - `IABTCF_CmpSdkID` is present but is not ours (another CMP, or a value we cannot read):
///   remove no public key. Only this SDK's private journal and record are dropped.
/// - `IABTCF_CmpSdkID` is absent: remove only the keys the journal recorded writing.
enum TcfClearRule {
    static func removable(_ current: [String: TcfValue?], written: Set<String>, ours: Set<Int>, tv: Bool) -> Set<String> {
        let iab = Set(current.keys.filter { $0.hasPrefix("IABTCF_") || (tv && $0 == "IABGPP_2_TCString") })
        guard let stamped = current["IABTCF_CmpSdkID"] else { return iab.intersection(written) }
        if case let .integer(id)? = stamped, ours.contains(id) { return iab }
        return []
    }
    /// The CMP IDs this SDK can stamp, plus the running lifecycle's own identity when it has one.
    static func ourIds(_ identity: Int? = nil) -> Set<Int> {
        Set([identity, CmpIdentity.COOKIEBEAM_CMP_ID, CmpIdentity.VALIDATION_CMP_ID].compactMap { $0 })
    }
}
