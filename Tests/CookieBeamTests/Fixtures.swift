import Foundation
@testable import CookieBeam

/// The shared SDK contract fixtures in `sdks/contract/fixtures/`, the same files every SDK's
/// tests read.
///
/// The config fixtures are generated from `lib/mobile/build-mobile-config.ts` and kept identical
/// to the server output by `tests/unit/mobile/mobile-config-contract.test.ts`; the conformance
/// and consent-log fixtures are shared cross-SDK cases. Lookup order: `$COOKIEBEAM_FIXTURES_DIR`,
/// then `sdks/contract/fixtures/`.
enum Fixtures {
    static let dayMs: Int64 = 24 * 60 * 60 * 1000

    static let sharedContract = "contract/fixtures"

    /// `sdks/` in this checkout (this file is `sdks/ios/Tests/CookieBeamTests/Fixtures.swift`).
    static var sdksDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // CookieBeamTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // sdks
    }

    static func exists(_ name: String) -> Bool {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["COOKIEBEAM_FIXTURES_DIR"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override).appendingPathComponent(name))
        }
        candidates.append(sdksDirectory.appendingPathComponent(sharedContract).appendingPathComponent(name))
        return candidates.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func read(_ name: String) -> String {
        var candidates: [URL] = []
        if let override = ProcessInfo.processInfo.environment["COOKIEBEAM_FIXTURES_DIR"], !override.isEmpty {
            candidates.append(URL(fileURLWithPath: override).appendingPathComponent(name))
        }
        candidates.append(sdksDirectory.appendingPathComponent(sharedContract).appendingPathComponent(name))
        for url in candidates {
            if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        }
        fatalError("missing fixture \(name); looked in \(candidates.map(\.path))")
    }

    static var deJson: String { read("mobile-config-v1-de.json") }
    static var usCaJson: String { read("mobile-config-v1-us-ca.json") }

    static var de: MobileConfig { try! MobileConfig.parse(deJson) }
    static var usCa: MobileConfig { try! MobileConfig.parse(usCaJson) }

    /// JSON null for ``edit(_:_:)``.
    static let null = NSNull()

    /// The fixture with JSON-level edits, e.g. `edit(deJson, ["version.consentRevision": 4])`.
    /// Values are JSON-compatible: String, Int, Bool, arrays, dictionaries or ``null``.
    static func edit(_ source: String, _ edits: KeyValuePairs<String, Any>) -> String {
        var root = (try! JSONSerialization.jsonObject(with: Data(source.utf8))) as! [String: Any]
        for (path, value) in edits {
            root = set(root, path.split(separator: ".").map(String.init), value)
        }
        let data = try! JSONSerialization.data(withJSONObject: root)
        return String(decoding: data, as: UTF8.self)
    }

    private static func set(_ node: [String: Any], _ path: [String], _ value: Any) -> [String: Any] {
        var copy = node
        let head = path[0]
        if path.count == 1 {
            copy[head] = value
        } else {
            let child = node[head] as? [String: Any] ?? [:]
            copy[head] = set(child, Array(path.dropFirst()), value)
        }
        return copy
    }

    /// Parses a JSON literal for ``edit(_:_:)`` values such as replacement arrays of objects.
    static func json(_ literal: String) -> Any {
        try! JSONSerialization.jsonObject(with: Data(literal.utf8), options: [.fragmentsAllowed])
    }
}
