import Foundation
import CoreFoundation
package struct TcfRestriction: Equatable { package var vendorId: Int; package var purposeId: Int; package var type: Int }
package struct TcfConfig {
    package var raw: [String: Any]; package var publisherCountryCode: String; package var lifetimeDays: Int; package var restrictions: [TcfRestriction]
    package var gdprApplies: Bool { raw["gdprApplies"] as? Bool == true }
    static func parse(_ text: String, warning: (String) -> Void = { _ in }) -> TcfConfig? {
        guard let raw = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { warning("invalid_tcf_config"); return nil }
        guard tcfInteger(raw["settingsVersion"]) == 1 else { warning("unsupported_settings_version"); return nil }
        let country = (raw["publisherCountryCode"] as? String ?? "").uppercased()
        guard raw["enabled"] as? Bool == true, countries.contains(country), country != "XK",
              let days = tcfInteger(raw["consentLifetimeDays"]), (1...395).contains(days) else { return nil }
        var seen = Set<String>()
        let restrictions = (raw["publisherRestrictions"] as? [Any] ?? []).compactMap { value -> TcfRestriction? in
            guard let r = value as? [String: Any], let v = tcfInteger(r["vendorId"]), let p = tcfInteger(r["purposeId"]), let t = tcfInteger(r["restrictionType"]),
                  (1...65535).contains(v), (1...11).contains(p), (0...2).contains(t), !(t == 2 && [1,3,4,5,6].contains(p)), seen.insert("\(v):\(p)").inserted else { return nil }
            return .init(vendorId: v, purposeId: p, type: t)
        }.sorted { $0.vendorId == $1.vendorId ? $0.purposeId < $1.purposeId : $0.vendorId < $1.vendorId }
        return .init(raw: raw, publisherCountryCode: country, lifetimeDays: days, restrictions: restrictions)
    }
    private static let countries = Set("AD AE AF AG AI AL AM AO AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BW BY BZ CA CD CF CG CH CI CK CL CM CN CO CR CU CV CW CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GT GU GW GY HK HN HR HT HU ID IE IL IM IN IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG US UY UZ VA VC VE VG VI VN VU WF WS XK YE YT ZA ZM ZW ".split(separator: " ").map(String.init))
}

private func tcfInteger(_ value: Any?) -> Int? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return Int(number.stringValue)
}
