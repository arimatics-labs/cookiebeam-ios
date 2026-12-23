import Foundation
package struct TcfLayerModel {
    package var vendorIds: [Int]; package var purposeIds: [Int]; package var specialFeatureIds: [Int]; package var specialPurposeIds: [Int]
    package var consentVendors: [Int: [Int]]; package var legitimateInterestVendors: [Int: [Int]]; package var vendorCount: Int
}
package enum LayerModels {
    package static func initial(_ config: TcfConfig, _ gvl: Gvl) -> TcfLayerModel {
        let selection = config.raw["vendorSelection"] as? [String: Any]
        let selected = selection?["mode"] as? String == "selected" ? Set(selection?["ids"] as? [Int] ?? []) : nil
        let vendors = gvl.vendors.compactMap { key, value -> (Int, [String: Any])? in
            guard let id = Int(key), selected == nil || selected!.contains(id), (value["deletedDate"] as? String ?? "").isEmpty else { return nil }
            return (id,value)
        }.sorted { $0.0 < $1.0 }
        var consent: [Int: [Int]] = [:]; var li: [Int: [Int]] = [:]
        for (id,v) in vendors {
            var purposes = Set(v["purposes"] as? [Int] ?? []); var interests = Set(v["legIntPurposes"] as? [Int] ?? [])
            let flexible = Set(v["flexiblePurposes"] as? [Int] ?? [])
            for r in config.restrictions where r.vendorId == id {
                if r.type == 0 { purposes.remove(r.purposeId); interests.remove(r.purposeId) }
                else if r.type == 1 && flexible.contains(r.purposeId) && interests.contains(r.purposeId) { interests.remove(r.purposeId); purposes.insert(r.purposeId) }
                else if r.type == 2 && flexible.contains(r.purposeId) && purposes.contains(r.purposeId) { purposes.remove(r.purposeId); interests.insert(r.purposeId) }
            }
            for p in purposes { consent[p, default: []].append(id) }
            for p in interests where ![1,3,4,5,6].contains(p) { li[p, default: []].append(id) }
        }
        return .init(vendorIds: vendors.map { $0.0 }, purposeIds: Set(Array(consent.keys) + Array(li.keys)).sorted(),
            specialFeatureIds: Set(vendors.flatMap { $0.1["specialFeatures"] as? [Int] ?? [] }).sorted(),
            specialPurposeIds: Set(vendors.flatMap { $0.1["specialPurposes"] as? [Int] ?? [] }).sorted(),
            consentVendors: consent, legitimateInterestVendors: li, vendorCount: vendors.count + (config.raw["nonTcfVendors"] as? [Any] ?? []).count)
    }
}

package struct StackSelection { package var stackIds: [Int]; package var purposeIds: [Int]; package var specialFeatureIds: [Int] }
extension LayerModels {
    /// tcf-layer1.ts selectStacks: greedy disjoint coverage; ties choose the lower ID.
    package static func stacks(_ gvl: Gvl, _ layer: TcfLayerModel) -> StackSelection {
        struct Stack { var id: Int; var purposes: Set<Int>; var features: Set<Int>; var size: Int { purposes.count + features.count } }
        var candidates = (gvl.raw["stacks"] as? [String: [String: Any]] ?? [:]).values.compactMap { raw -> Stack? in
            guard let id = raw["id"] as? Int else { return nil }
            let stack = Stack(id: id, purposes: Set(raw["purposes"] as? [Int] ?? []), features: Set(raw["specialFeatures"] as? [Int] ?? []))
            return stack.size > 0 && stack.purposes.isSubset(of: Set(layer.purposeIds)) && stack.features.isSubset(of: Set(layer.specialFeatureIds)) ? stack : nil
        }.sorted { $0.id < $1.id }
        var chosen: [Stack] = []; var purposes = Set<Int>(); var features = Set<Int>()
        while true {
            let available = candidates.filter { $0.purposes.isDisjoint(with: purposes) && $0.features.isDisjoint(with: features) }
            guard let best = available.sorted(by: { $0.size == $1.size ? $0.id < $1.id : $0.size > $1.size }).first else { break }
            chosen.append(best); candidates.removeAll { $0.id == best.id }; purposes.formUnion(best.purposes); features.formUnion(best.features)
        }
        let useful = chosen.filter { $0.size > 1 }
        let usedPurposes = Set(useful.flatMap { $0.purposes }); let usedFeatures = Set(useful.flatMap { $0.features })
        return .init(stackIds: useful.map { $0.id }.sorted(), purposeIds: layer.purposeIds.filter { !usedPurposes.contains($0) }, specialFeatureIds: layer.specialFeatureIds.filter { !usedFeatures.contains($0) })
    }
}

package struct VendorLinks { package var id: Int; package var privacy: String?; package var legitimateInterest: String?; package var storage: String? }
extension LayerModels {
    package static func links(_ config: TcfConfig, _ gvl: Gvl, language: String) -> [VendorLinks] {
        func normalize(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "_", with: "-") }
        func safe(_ value: Any?) -> String? {
            guard let text = value as? String else { return nil }
            let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower.hasPrefix("https://") || lower.hasPrefix("http://") ? text : nil
        }
        let wanted = normalize(language); let primary = wanted.components(separatedBy: "-")[0]
        let layer = initial(config, gvl)
        return layer.vendorIds.map { id in
            let vendor = gvl.vendors[String(id)]!
            let urls = (vendor["urls"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
            func lang(_ entry: [String: Any]) -> String { normalize(entry["langId"] as? String ?? "") }
            let picked = urls.first { !wanted.isEmpty && lang($0) == wanted }
                ?? urls.first { !primary.isEmpty && lang($0).components(separatedBy: "-")[0] == primary } ?? urls.first
            let privacy = safe(picked?["privacy"]) ?? urls.compactMap { safe($0["privacy"]) }.first ?? safe(vendor["policyUrl"])
            let usesLi = layer.legitimateInterestVendors.values.contains { $0.contains(id) }
            let li = usesLi ? (safe(picked?["legIntClaim"]) ?? urls.compactMap { safe($0["legIntClaim"]) }.first) : nil
            return .init(id: id, privacy: privacy, legitimateInterest: li, storage: safe(vendor["deviceStorageDisclosureUrl"]))
        }
    }
}
