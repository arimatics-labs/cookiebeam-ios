import SwiftUI
import CookieBeam

// Rendering-only types, internal to the native UI. The Foundation snapshot adapter
// must supply these from LayerModels and the *same* active display GVL, never from
// an independent network request. No public initializer can inject consent signals.
struct TcfStandardText: Identifiable {
    let id: Int
    let name: String
    let description: String
    var illustrations: [String] = []
}
struct TcfInitialText: Identifiable {
    enum Kind: String { case stack, purpose, specialFeature, specialPurpose }
    let kind: Kind
    let text: TcfStandardText
    var id: String { kind.rawValue + "-" + String(text.id) }
}
struct TcfPurposeRow: Identifiable {
    let text: TcfStandardText
    var consentVendors: [Int] = []
    var liVendors: [Int] = []
    var id: Int { text.id }
}
struct TcfVendorRow: Identifiable {
    let id: Int
    let name: String
    var consentPurposes: [Int] = []
    var liPurposes: [Int] = []
    /// Already resolved standard GVL names, legal bases, retention, data categories,
    /// maximum storage and non-cookie access; the view does not compute eligibility.
    var details: [TcfDetail] = []
    var privacyURL: URL?
    var legitimateInterestURL: URL?
    var storageURL: URL?
}
struct TcfDetail: Identifiable {
    let id: String
    let label: String
    let value: String
}
struct TcfOtherVendor: Identifiable { let id: Int; let name: String; let description: String; var policyURL: URL? }
struct TcfPresentation {
    let revision: String
    let displayLanguage: String
    let vendorCount: Int
    let lifetimeDays: Int
    let privacyChoicesLocation: String
    var copy: [String: String] = [:]
    var initialTexts: [TcfInitialText] = []
    var purposes: [TcfPurposeRow] = []
    var specialFeatures: [TcfStandardText] = []
    var specialPurposes: [TcfStandardText] = []
    var features: [TcfStandardText] = []
    /// GVL v3 `standardTexts.features` (TCF Policies App. B B(f), 5.0.b): shown verbatim first in the Features section.
    var featuresStandardText: String?
    var vendors: [TcfVendorRow] = []
    var nonTcfVendors: [TcfOtherVendor] = []
    var additionalProviders: [TcfOtherVendor] = []
    var storageKeys: [String] = []
    var savedChoices: TcfChoices?
    var savedAtpConsents: Set<Int> = []
    var eligibleLiPurposes: Set<Int> = []
    var eligibleLiVendors: Set<Int> = []
    var privacyURL: URL?
    func text(_ key: String) -> String { Self.text(key, in: copy) }
    /// The config's value for `key` unless empty or a placeholder, else the English fallback.
    static func text(_ key: String, in copy: [String: String]) -> String {
        TcfCopy.text(key, copy: copy)
    }
    /// The storage disclosure with `{days}` and `{keys}` filled in (same join as Android).
    var storageDisclosure: String {
        text("tcf.native.storageDisclosure")
            .replacingOccurrences(of: "{days}", with: String(lifetimeDays))
            .replacingOccurrences(of: "{keys}", with: storageKeys.joined(separator: ", "))
    }
    func counted(_ key: String, _ count: Int) -> String {
        let variants = text(key).components(separatedBy: "|")
        return variants[count == 1 ? 0 : min(1, variants.count - 1)].replacingOccurrences(of: "{count}", with: String(count))
    }
}

@MainActor
final class TcfUiSession: ObservableObject {
    enum Page: Equatable { case initial, secondary, vendors, legitimateInterest }
    let snapshot: TcfPresentation
    let reopened: Bool
    @Published var page: Page
    @Published private(set) var choices: TcfChoices
    @Published private(set) var atpConsents: Set<Int>
    @Published private(set) var saving = false
    @Published private(set) var failed = false
    private let isCurrent: () -> Bool
    private let commit: (TcfAction, Int) async throws -> Void
    let finish: () -> Void
    init(snapshot: TcfPresentation, reopened: Bool, isCurrent: @escaping () -> Bool,
         commit: @escaping (TcfAction, Int) async throws -> Void, finish: @escaping () -> Void) {
        self.snapshot = snapshot; self.reopened = reopened; self.isCurrent = isCurrent; self.commit = commit; self.finish = finish
        page = reopened ? .secondary : .initial
        choices = snapshot.savedChoices ?? TcfChoices(purposeLegitimateInterests: snapshot.eligibleLiPurposes,
            vendorLegitimateInterests: snapshot.eligibleLiVendors)
        atpConsents = snapshot.savedAtpConsents
    }
    func binding(_ path: WritableKeyPath<TcfChoices, Set<Int>>, id: Int, objection: Bool = false) -> Binding<Bool> {
        Binding(get: { objection != self.choices[keyPath: path].contains(id) }, set: { value in
            guard !self.saving else { return }
            if value != objection { self.choices[keyPath: path].insert(id) } else { self.choices[keyPath: path].remove(id) }
        })
    }
    func providerBinding(_ id: Int) -> Binding<Bool> {
        Binding(get: { self.atpConsents.contains(id) }, set: { value in
            guard !self.saving else { return }
            if value { self.atpConsents.insert(id) } else { self.atpConsents.remove(id) }
        })
    }
    func perform(_ action: TcfAction, screen: Int) async {
        guard !saving, isCurrent() else { failed = true; return }
        saving = true; failed = false; defer { saving = false }
        do { try await commit(action, screen); finish() } catch { failed = true }
    }
    func save() async { await perform(.save(choices, atpConsents: atpConsents), screen: 2) }
    func back() {
        guard !saving else { return }
        if page == .vendors || page == .legitimateInterest { page = .secondary }
        else if page == .secondary && !reopened { page = .initial }
        else if reopened { finish() }
    }
}
