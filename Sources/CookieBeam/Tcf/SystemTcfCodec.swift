#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
/// Production codec binds the engine to the published environment; no app-supplied identity.
final class SystemTcfCodec: TcfCodec {
    private var cachedEngine: TcfEngine?
    private let environment: () -> [String: Any]
    private let tv: Bool
    init(environment: @escaping () -> [String: Any], tv: Bool) {
        self.environment = environment; self.tv = tv
    }
    private func engine() throws -> TcfEngine {
        if let cachedEngine { return cachedEngine }
        let loaded = try TcfEngine(); cachedEngine = loaded; return loaded
    }
    func encode(_ input: TcfEncodingInput) throws -> TcfDecoded {
        let choices = try JSONSerialization.jsonObject(with: JSONEncoder().encode(input.choices))
        let result = try engine().encode([
            "gvl": input.gvl.raw, "environment": environment(), "now": input.now,
            "language": input.language, "publisherCountryCode": input.config.publisherCountryCode,
            "consentScreen": input.screen, "platformKind": tv ? "tv" : "phone", "choices": choices,
            "publisherRestrictions": input.config.restrictions.map { ["vendorId": $0.vendorId, "purposeId": $0.purposeId, "restrictionType": $0.type] },
        ])
        guard let tc = result["tcString"] as? String else { throw TcfEngine.Failure.invalidResult }
        return try decode(tc)
    }
    func decode(_ tc: String) throws -> TcfDecoded {
        let result = try engine().decode(tc)
        guard let cmp = result["cmpId"] as? Int, let day = result["dayMs"] as? Int64,
              result["lastUpdatedMs"] as? Int64 == day, result["isServiceSpecific"] as? Bool == true,
              result["useNonStandardTexts"] as? Bool == false, result["purposeOneTreatment"] as? Bool == false,
              let policy = result["tcfPolicyVersion"] as? Int else { throw TcfEngine.Failure.invalidResult }
        let choices = try JSONDecoder().decode(TcfChoices.self, from: JSONSerialization.data(withJSONObject: result))
        return .init(tcString: tc, cmpId: cmp, dayMs: day, policy: policy, choices: choices)
    }
    func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] {
        var input: [String: Any] = ["tcString": decoded.tcString, "environment": environment(), "platformKind": tv ? "tv" : "phone",
            "purposeCount": (gvl.raw["purposes"] as? [String: Any] ?? [:]).count,
            "specialFeatureCount": (gvl.raw["specialFeatures"] as? [String: Any] ?? [:]).count]
        if let ac { input["addtlConsent"] = ac }
        let response = try engine().restore(input)
        guard let values = response["set"] as? [String: Any] else { throw TcfEngine.Failure.invalidResult }
        var result: [String: TcfValue] = [:]
        for (key, value) in values {
            if let string = value as? String { result[key] = .text(string) }
            else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let integer = Int(number.stringValue) { result[key] = .integer(integer) }
            else { throw TcfEngine.Failure.invalidResult }
        }
        _ = try KeyWritePlan.make([], result, tv: tv) // enforce the C1 key/type allow-list
        return result
    }
}
#endif
