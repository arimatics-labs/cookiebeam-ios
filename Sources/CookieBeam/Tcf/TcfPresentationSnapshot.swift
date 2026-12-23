import Foundation

/// Package-only, detached UI input. Config/GVL accessors parse fresh values so
/// no Foundation reference container can mutate the binding's active state.
package struct TcfPresentationSnapshot {
    package let revision: String
    private let configurationJSON: String
    private let gvlJSON: String
    package let displayLanguage: String
    package let tcData: TcData?
    /// Saved selection, limited to currently configured provider IDs.
    package let additionalConsentProviderIds: Set<Int>
    package let availableAdditionalConsentProviderIds: Set<Int>
    package let additionalConsentProviderNames: [Int: String]
    package var config: TcfConfig { TcfConfig.parse(configurationJSON)! }
    package var gvl: Gvl { try! Gvl.parse(gvlJSON) }
    package var layer: TcfLayerModel { LayerModels.initial(config, gvl) }
    init(revision: String, config: TcfConfig, gvl: Gvl, displayLanguage: String, tcData: TcData?, additionalConsentProviderIds: Set<Int>) throws {
        self.revision = revision
        configurationJSON = String(decoding: try JSONSerialization.data(withJSONObject: config.raw), as: UTF8.self)
        gvlJSON = try gvl.source ?? String(decoding: JSONSerialization.data(withJSONObject: gvl.raw), as: UTF8.self)
        self.displayLanguage = displayLanguage; self.tcData = tcData
        let ac = config.raw["additionalConsent"] as? [String: Any]
        let available = ac?["enabled"] as? Bool == true ? Set((ac?["providerIds"] as? [Int] ?? []).filter { $0 > 0 }) : []
        availableAdditionalConsentProviderIds = available
        self.additionalConsentProviderIds = additionalConsentProviderIds.intersection(available)
        var names: [Int: String] = [:]
        for provider in ac?["providers"] as? [[String: Any]] ?? [] {
            if let id = provider["id"] as? Int, available.contains(id), let name = provider["name"] as? String,
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { names[id] = name }
        }
        additionalConsentProviderNames = names
    }
}
