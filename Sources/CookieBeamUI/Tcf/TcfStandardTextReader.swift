import Foundation

/// Converts an already resolved GVL text dictionary into native display values.
/// No fallback prose, HTML conversion, truncation, or consent eligibility decisions.
enum TcfStandardTextReader {
    enum Failure: Error { case malformedOfficialText }
    static func read(_ raw: [String: Any]) throws -> [TcfStandardText] {
        try raw.map { key, value in
            guard let id = Int(key), id > 0, let item = value as? [String: Any],
                  let name = item["name"] as? String, let description = item["description"] as? String else {
                throw Failure.malformedOfficialText
            }
            let illustrations: [String]
            if let values = item["illustrations"] {
                guard let strings = values as? [String] else { throw Failure.malformedOfficialText }
                illustrations = strings
            } else { illustrations = [] }
            return TcfStandardText(id: id, name: name, description: description, illustrations: illustrations)
        }.sorted { $0.id < $1.id }
    }
}
