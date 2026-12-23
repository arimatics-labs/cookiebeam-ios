import Combine
import Foundation
import SwiftUI
import CookieBeam

/// Device parity mode (DEBUG builds only, `COOKIEBEAM_TCF_FIXTURE=1`). The sample talks to no
/// server: config and GVL are the shared contract fixtures bundled from
/// `sdks/contract/fixtures/tcf`, and the clock is pinned to the corpus case's `now`, so the
/// keys the real platform adapter writes can be compared byte for byte with the corpus.
enum ParityFixture {
    #if DEBUG
    static var enabled: Bool { ProcessInfo.processInfo.environment["COOKIEBEAM_TCF_FIXTURE"] == "1" }
    #else
    static let enabled = false
    #endif
    /// IAB submission evidence (DEBUG only, `COOKIEBEAM_TCF_SUBMISSION=1`): the real GVL v186 and the
    /// vendors the Android evidence uses, served offline with the real clock. Production serves no TCF
    /// block while the server switch is off, so the live validation banner can't render a layer yet.
    #if DEBUG
    static var submission: Bool { !enabled && ProcessInfo.processInfo.environment["COOKIEBEAM_TCF_SUBMISSION"] == "1" }
    #else
    static let submission = false
    #endif
    /// GVL v186: 1, 10 consent only; 2, 4 special features; 11, 14, 20, 28 legitimate interest; 52 both.
    static let submissionVendors = [1, 2, 4, 10, 11, 14, 20, 28, 52]
    static let bannerId = "2a7ccf5b-eecd-457d-b09e-684195483e6b"
    static let environment = "staging"

    static var now: Int64? {
        ProcessInfo.processInfo.environment["COOKIEBEAM_TCF_NOW"].flatMap(Int64.init)
    }

    static func resource(_ name: String) throws -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json") else {
            throw ParityFixtureError(message: "Missing bundled fixture \(name).json")
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The validation config re-pointed at GVL v186, the submission vendors and one non-TCF partner.
    static func submissionConfig() throws -> String {
        guard var tcf = try JSONSerialization.jsonObject(with: Data(resource("validation-staging").utf8)) as? [String: Any],
              var gvl = tcf["gvl"] as? [String: Any] else { throw ParityFixtureError(message: "Invalid validation-staging.json") }
        gvl["vendorListVersion"] = 186; gvl["lastUpdated"] = "2026-11-19T16:00:24Z"
        tcf["gvl"] = gvl
        tcf["vendorSelection"] = ["mode": "selected", "ids": submissionVendors]
        tcf["nonTcfVendors"] = [["id": "sample-analytics", "name": "Sample analytics partner", "privacyPolicyUrl": "https://analytics.example/privacy"]]
        return String(decoding: try JSONSerialization.data(withJSONObject: tcf), as: UTF8.self)
    }

    /// GVL v186 in English or German. The German snapshot carries no `language` field, so it is
    /// tagged here; otherwise the saved consent language would read EN under German texts.
    static func submissionGvl(german: Bool) throws -> String {
        guard german else { return try resource("full-snapshot") }
        guard var gvl = try JSONSerialization.jsonObject(with: Data(resource("full-snapshot-de").utf8)) as? [String: Any] else {
            throw ParityFixtureError(message: "Invalid full-snapshot-de.json")
        }
        gvl["language"] = "de"
        return String(decoding: try JSONSerialization.data(withJSONObject: gvl), as: UTF8.self)
    }

    /// Every IAB key in standard defaults, as sorted JSON (integers stay integers).
    static func storedKeys() -> String {
        let all = UserDefaults.standard.dictionaryRepresentation()
        let iab = all.filter { $0.key.hasPrefix("IABTCF_") || $0.key.hasPrefix("IABGPP_") }
        guard JSONSerialization.isValidJSONObject(iab),
              let data = try? JSONSerialization.data(withJSONObject: iab, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

struct ParityFixtureError: Error { let message: String }

/// Offline ``ConsentApi`` for parity mode: the demo mobile config re-scoped to the validation
/// banner, with the corpus TCF config attached, and the corpus GVL. Logs are dropped.
final class ParityFixtureApi: ConsentApi, @unchecked Sendable {
    private let config: String
    private let gvl: String
    init(tcfConfig: String, gvl: String) throws {
        var root = try JSONSerialization.jsonObject(with: Data(DemoConsentApi.demoConfig.utf8)) as? [String: Any] ?? [:]
        root["banner"] = ["publicId": ParityFixture.bannerId, "id": ParityFixture.bannerId]
        root["environment"] = ["slug": ParityFixture.environment, "isProduction": false]
        root["tcf"] = try JSONSerialization.jsonObject(with: Data(tcfConfig.utf8))
        config = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        self.gvl = gvl
    }
    func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
        .fetched(body: config, etag: nil)
    }
    func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult {
        .fetched(body: gvl, etag: nil)
    }
    func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { .skipped }
}

/// Read-only dump of the stored IAB keys for the instrumented tests (parity mode only).
struct ParityKeyDump: View {
    @State private var keys = ParityFixture.storedKeys()
    var body: some View {
        Text(keys)
            .font(.caption2)
            .accessibilityIdentifier("tcf-stored-keys")
            .accessibilityLabel(keys)
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)) { _ in
                keys = ParityFixture.storedKeys()
            }
            .onAppear { keys = ParityFixture.storedKeys() }
    }
}
