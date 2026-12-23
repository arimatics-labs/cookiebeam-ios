import SwiftUI
import CookieBeam
import CookieBeamUI

@main
struct CookieBeamSampleApp: App {
    @StateObject private var sample = SampleState()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(sample).task { await sample.start() } }
    }
}

@MainActor
final class SampleState: ObservableObject {
    let consent: CookieBeamConsent
    @Published var model: TcfConsentModel?
    @Published var error: String?
    private let resetForEvidence: Bool
    init() {
        let env = ProcessInfo.processInfo.environment
        let fixture = ParityFixture.enabled
        let validation = fixture || env["COOKIEBEAM_TCF_VALIDATION"] == "1"
        let options = CookieBeamOptions(
            publicBannerId: fixture ? ParityFixture.bannerId : env["COOKIEBEAM_BANNER_ID"] ?? (validation ? ParityFixture.bannerId : "demo"),
            environment: fixture ? ParityFixture.environment : env["COOKIEBEAM_ENV"] ?? (validation ? "staging" : "production"),
            language: env["COOKIEBEAM_TCF_LANGUAGE"] ?? Locale.preferredLanguages.first)
        #if DEBUG
        resetForEvidence = validation && env["COOKIEBEAM_TCF_RESET"] == "1"
        #else
        resetForEvidence = false
        #endif
        let storage = KeychainConsentStorage()
        do {
            let api: ConsentApi
            var clock: () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
            if fixture {
                // Offline corpus inputs and the corpus case's clock; never used by release builds.
                api = try ParityFixtureApi(tcfConfig: ParityFixture.resource("validation-staging"),
                                           gvl: ParityFixture.resource("synthetic-v100"))
                if let now = ParityFixture.now { clock = { now } }
            } else if ParityFixture.submission && validation {
                api = try ParityFixtureApi(tcfConfig: ParityFixture.submissionConfig(),
                                           gvl: ParityFixture.submissionGvl(german: options.language?.lowercased().hasPrefix("de") == true))
            } else if validation || env["COOKIEBEAM_BANNER_ID"] != nil {
                api = HttpConsentApi(baseUrl: env["COOKIEBEAM_BASE_URL"] ?? HttpConsentApi.defaultBaseUrl)
            } else {
                api = DemoConsentApi()
            }
            let snapshot = fixture || ParityFixture.submission ? nil : try Bundle.main.url(forResource: "cookiebeam-tcf-snapshot", withExtension: "json")
                .map { try String(contentsOf: $0, encoding: .utf8) }
            // DRAFT-COPY: privacyChoicesLocation must match the app's actual settings route.
            consent = try CookieBeamConsent(options: options, storage: storage, api: api,
                tcf: .init(enabled: validation, privacyChoicesLocation: "Settings → Privacy choices", bundledSnapshot: snapshot),
                clock: clock)
        } catch {
            // Construction failure remains fail-closed: start() never refreshes or presents this fallback.
            consent = CookieBeamConsent(options: options, storage: storage, api: DemoConsentApi())
            self.error = "Privacy choices could not be initialized." // DRAFT-COPY
            return
        }
        do { model = try TcfConsentModel(consent: consent) }
        catch { self.error = "Privacy choices could not be initialized." } // DRAFT-COPY
        // Evidence reset before any view appears (the model has installed the key writer), so no
        // launch ever presents, or observes, the previous test's state. A failed reset stays
        // fail-closed: start() neither refreshes nor presents.
        if resetForEvidence, self.error == nil {
            do { try consent.clearTcfKeys(); consent.reset() }
            catch { self.error = "Privacy choices could not be initialized." } // DRAFT-COPY
        }
    }
    private var probeReport = "not run"
    /// Evidence diagnostics only: status and seconds, or the error code, of one plain GET per URL.
    private static func networkProbes() async -> String {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 12
        let session = URLSession(configuration: configuration)
        let urls = [
            "https://cookiebeam.com/api/v1/mobile/config?bannerId=2a7ccf5b-eecd-457d-b09e-684195483e6b&env=production&lang=en",
            "https://cookiebeam.com/api/health",
            "https://www.cloudflare.com/cdn-cgi/trace",
            "https://github.com/robots.txt", // control: no HTTP/3
        ]
        return await withTaskGroup(of: String.self) { group in
            for text in urls {
                group.addTask {
                    guard let url = URL(string: text) else { return "bad url" }
                    let started = Date(), host = (url.host ?? "") + url.path
                    do {
                        let (_, response) = try await session.data(from: url)
                        return "\(host)=\((response as? HTTPURLResponse)?.statusCode ?? 0) in \(String(format: "%.1f", Date().timeIntervalSince(started)))s"
                    } catch {
                        return "\(host)=error \((error as NSError).code) after \(String(format: "%.1f", Date().timeIntervalSince(started)))s"
                    }
                }
            }
            var lines: [String] = []
            for await line in group { lines.append(line) }
            return lines.sorted().joined(separator: "; ")
        }
    }
    func start() async {
        guard error == nil, let model else { return }
        do {
            do { _ = try await consent.refresh() }
            catch {
                // Evidence launches only: one more try after a pause, so a single failed request to
                // the live server doesn't cost a whole Mac run (run 47332671142 stopped at its first
                // policy test with no reason on screen).
                guard resetForEvidence else { throw error }
                // Three runs in a row timed out here while the runner's own curl got an answer in
                // under a second, so tell this app's network apart from the SDK's client: plain
                // requests to our endpoint and to two other hosts run next to the retry.
                async let probes = Self.networkProbes()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                do { _ = try await consent.refresh() }
                catch { probeReport = await probes; throw error }
            }
            model.showBannerIfNeeded()
        } catch {
            // The reason is shown on evidence launches so a failed run names it in its screen dump.
            self.error = "Privacy choices are unavailable. Please try again." + (resetForEvidence ? " [probes: \(probeReport)] [\(error)]" : "") // DRAFT-COPY
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var sample: SampleState
    var body: some View {
        if let model = sample.model {
            SampleSettings(model: model, error: sample.error)
                .cookieBeamConsent(model: model)
        } else {
            Text(sample.error ?? "Privacy choices are unavailable. Please try again.") // DRAFT-COPY
        }
    }
}

struct SampleSettings: View {
    @ObservedObject var model: TcfConsentModel
    let error: String?
    private var vendorAllowed: Bool {
        model.status == .current && model.data?.purposeConsents.contains(1) == true && model.data?.vendorConsents.contains(1) == true
    }
    var body: some View {
        NavigationView {
            List {
                if let error { Text(error) }
                Section("Settings") { // DRAFT-COPY: sample navigation
                    PrivacyChoicesButton(model: model)
                }
                Section("Local vendor stand-in") { // DRAFT-COPY; no advertising SDK or network request.
                    if vendorAllowed {
                        Text("Running with purpose and partner consent").accessibilityIdentifier("vendor-running") // DRAFT-COPY
                    } else {
                        Text("Stopped until consent permits access").accessibilityIdentifier("vendor-stopped") // DRAFT-COPY
                    }
                }
                if ParityFixture.enabled {
                    Section("Stored keys") { // DRAFT-COPY: test-only diagnostics
                        ParityKeyDump()
                        // Read-only SDK state for failure messages in the instrumented tests.
                        Text("status=\(model.status.rawValue) lastError=\(model.lastError.map { String(describing: $0) } ?? "none")")
                            .font(.caption2).accessibilityIdentifier("tcf-status")
                    }
                }
                if model.lastError != nil {
                    Text("Privacy choices are unavailable. Please try again.").accessibilityIdentifier("presentation-unavailable") // DRAFT-COPY
                }
            }.navigationTitle("CookieBeam sample")
        }
    }
}

/// Offline ``ConsentApi`` serving a small opt-in demo config; logs are accepted and dropped.
final class DemoConsentApi: ConsentApi, @unchecked Sendable {
    func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
        .fetched(body: Self.demoConfig, etag: nil)
    }

    func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult {
        .skipped
    }

    static let demoConfig = #"""
    {
      "schemaVersion": 1,
      "banner": { "publicId": "demo", "id": "demo" },
      "environment": { "slug": "production", "isProduction": true },
      "version": { "number": 1, "publishedAt": null, "configHash": "demo", "consentRevision": 1 },
      "consent": { "expiresAfterDays": 182 },
      "language": { "requested": "en", "resolved": "en", "default": "en", "available": ["en"] },
      "texts": {
        "banner": {
          "title": "We value your privacy",
          "description": "This demo app uses <b>no real trackers</b>. Choose what it may pretend to run. <a href=\"https://example.com/privacy\">Privacy policy</a>",
          "acceptAll": "Accept all",
          "rejectAll": "Reject all",
          "showPreferences": "Manage preferences",
          "closeLabel": null
        },
        "preferences": {
          "title": "Privacy preferences",
          "acceptAll": "Accept all",
          "rejectAll": "Reject all",
          "save": "Save choices",
          "closeLabel": "Close"
        }
      },
      "categories": [
        { "id": "necessary", "required": true, "defaultEnabled": true, "name": "Strictly necessary",
          "description": "Required for the app to work.", "consentModeKeys": ["security_storage"] },
        { "id": "analytics", "required": false, "defaultEnabled": false, "name": "Analytics",
          "description": "Helps us understand usage.", "consentModeKeys": ["analytics_storage"] },
        { "id": "marketing", "required": false, "defaultEnabled": false, "name": "Marketing",
          "description": "Personalised advertising.", "consentModeKeys": ["ad_storage", "ad_user_data", "ad_personalization"] }
      ],
      "consentMode": {
        "enabled": true,
        "defaults": {
          "ad_storage": "denied", "ad_user_data": "denied", "ad_personalization": "denied",
          "analytics_storage": "denied", "functionality_storage": "denied",
          "personalization_storage": "denied", "security_storage": "granted"
        }
      },
      "regional": {
        "country": null, "region": null, "matched": false, "ruleId": null, "frameworkId": null,
        "consentModel": "opt-in", "showBanner": true, "autoGrantCategories": [],
        "defaultGrantedCategories": ["necessary"], "scopedCategories": null,
        "consentExpiryDays": null, "privacySignalMode": null, "showDoNotSellLink": false
      },
      "links": { "privacyPolicyUrl": "https://example.com/privacy", "cookiePolicyUrl": null }
    }
    """#
}
