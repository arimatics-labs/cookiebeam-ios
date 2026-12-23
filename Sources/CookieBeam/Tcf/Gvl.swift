import Foundation
package struct Gvl {
    package let raw: [String: Any]
    /// Cast once. As a computed property this re-bridged the whole vendor map on every read, and the
    /// layer models read it once per vendor: with the full list (1,042 vendors) one presentation took
    /// seconds on the main thread (Mac run 47321530568, hang samples).
    package let vendors: [String: [String: Any]]
    /// The text this list was parsed from, so a snapshot can carry it without serialising `raw` again.
    let source: String?
    package init(raw: [String: Any]) { self.init(raw: raw, source: nil) }
    private init(raw: [String: Any], source: String?) {
        self.raw = raw; self.source = source
        vendors = raw["vendors"] as? [String: [String: Any]] ?? [:]
    }
    package var version: Int { raw["vendorListVersion"] as? Int ?? 0 }
    package var policy: Int { raw["tcfPolicyVersion"] as? Int ?? 0 }
    static func parse(_ text: String) throws -> Gvl {
        guard let raw = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              raw["vendors"] is [String: Any], raw["vendorListVersion"] is Int, raw["tcfPolicyVersion"] is Int else { throw CocoaError(.coderReadCorrupt) }
        return Gvl(raw: raw, source: text)
    }
}
