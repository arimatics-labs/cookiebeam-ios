import Foundation

/// Expected device keys from the shared conformance corpus (`sdks/contract/fixtures/tcf/cases.json`,
/// bundled into the UI-test runner unchanged).
///
/// Most corpus rows are encoded with the isolated test-engine identity (the row's `cmpId`), while
/// the sample runs the production engine with the registered CMP ID 526 (#6316). The two
/// encodings differ only
/// in `IABTCF_CmpSdkID` and in the 12-bit CmpId field of the core segment: bits 78-89, which are
/// exactly base64url characters 13 and 14 (version 6 + created 36 + lastUpdated 36 bits = 78).
/// `expectedKeys` rewrites only that field, after checking that it holds the row's own identity.
struct ParityCorpus {
    enum Failure: Error, CustomStringConvertible {
        case missingCase(String), malformed(String), identityField(String)
        var description: String {
            switch self {
            case let .missingCase(id): return "corpus case \(id) not found"
            case let .malformed(id): return "corpus case \(id) has no expected keys"
            case let .identityField(id): return "corpus case \(id): CmpId field does not hold the row identity"
            }
        }
    }
    struct Expectation {
        let now: Int64
        let set: [String: Any]
        let absent: [String]
    }

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
    private let cases: [String: [String: Any]]

    init(data: Data) throws {
        let rows = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        cases = Dictionary(rows.compactMap { row in (row["id"] as? String).map { ($0, row) } }, uniquingKeysWith: { first, _ in first })
    }

    static func cmpIdField(_ id: Int) -> String {
        String([alphabet[(id >> 6) & 63], alphabet[id & 63]])
    }
    static func cmpId(in tcString: String) -> Int? {
        let chars = Array(tcString)
        guard chars.count > 14, let high = alphabet.firstIndex(of: chars[13]), let low = alphabet.firstIndex(of: chars[14]) else { return nil }
        return high << 6 | low
    }

    /// The keys a device with `identity` must hold after replaying case `id`. With `tv`, a phone
    /// row gains the TV dual write (`IABGPP_2_TCString` equal to the TC string, C1; pinned by the
    /// corpus row `tv-dual`).
    func expectation(_ id: String, identity: Int, tv: Bool = false) throws -> Expectation {
        guard let row = cases[id] else { throw Failure.missingCase(id) }
        guard let keys = (row["expect"] as? [String: Any])?["keys"] as? [String: Any],
              var set = keys["set"] as? [String: Any], let now = (row["now"] as? NSNumber)?.int64Value else { throw Failure.malformed(id) }
        let rowIdentity = row["cmpId"] as? Int
        if let rowIdentity, rowIdentity != identity {
            set["IABTCF_CmpSdkID"] = identity
            for key in ["IABTCF_TCString", "IABGPP_2_TCString"] {
                guard let value = set[key] as? String else { continue }
                guard Self.cmpId(in: value) == rowIdentity else { throw Failure.identityField(id) }
                var chars = Array(value)
                chars.replaceSubrange(13...14, with: Self.cmpIdField(identity))
                set[key] = String(chars)
            }
        }
        if tv, row["platformKind"] as? String != "tv", let tcString = set["IABTCF_TCString"] { set["IABGPP_2_TCString"] = tcString }
        return Expectation(now: now, set: set, absent: keys["absent"] as? [String] ?? [])
    }

    /// Compares a device dump with an expectation; returns readable mismatches (empty = equal).
    static func mismatches(device: [String: Any], expected: Expectation) -> [String] {
        var problems: [String] = []
        let iab = device.filter { $0.key.hasPrefix("IABTCF_") || $0.key.hasPrefix("IABGPP_") }
        for key in Set(iab.keys).union(expected.set.keys).sorted() {
            let actual = iab[key].map { "\($0)" }
            let wanted = expected.set[key].map { "\($0)" }
            if actual != wanted { problems.append("\(key): device=\(actual ?? "absent") corpus=\(wanted ?? "absent")") }
        }
        for key in expected.absent where iab[key] != nil { problems.append("\(key): must be absent") }
        return problems
    }
}
