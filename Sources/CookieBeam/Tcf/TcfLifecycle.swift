import Foundation

package protocol TcfPersistence: AnyObject {
    func readPrivate() -> TcfPrivateRead
    /// Must synchronously persist or throw before any public key may change.
    func writePrivate(_ value: String) throws
    /// Every owned key that is present. A value of a type the IAB key table never uses (a Bool,
    /// an array, a Double) is `nil`: the name is kept so lifecycle removes it, the value is never
    /// coerced or read as consent. Same contract as Android's `Map<String, TcfValue?>`.
    func readPublic() throws -> [String: TcfValue?]
    func commitPublic(_ plan: KeyWritePlan) throws
}
package enum TcfPrivateRead { case absent, unreadable, readable(String) }
struct TcfRecord: Codable {
    var tcString: String; var addtlConsent: String?; var savedAt: Int64
    var method: String; var consentLifetimeDays: Int
    var decidedAt: Int64 = 0; var consentLanguage = "en"; var consentId = ""
    var grantedCategories: Set<String> = []; var logPending = true; var consentScreen = 1
}
struct TcfJournal: Codable {
    var schema = 1; var record: TcfRecord? = nil; var writtenKeys: Set<String> = []
    var generation: Int64 = 0; var keysCommittedGeneration: Int64 = 0
}
package struct TcfChoices: Codable {
    package var purposeConsents: Set<Int>; package var purposeLegitimateInterests: Set<Int>
    package var vendorConsents: Set<Int>; package var vendorLegitimateInterests: Set<Int>
    package var specialFeatureOptins: Set<Int>; package var disclosedVendors: Set<Int>
    package init(purposeConsents: Set<Int> = [], purposeLegitimateInterests: Set<Int> = [], vendorConsents: Set<Int> = [], vendorLegitimateInterests: Set<Int> = [], specialFeatureOptins: Set<Int> = [], disclosedVendors: Set<Int> = []) {
        self.purposeConsents = purposeConsents; self.purposeLegitimateInterests = purposeLegitimateInterests
        self.vendorConsents = vendorConsents; self.vendorLegitimateInterests = vendorLegitimateInterests
        self.specialFeatureOptins = specialFeatureOptins; self.disclosedVendors = disclosedVendors
    }
}
package enum TcfAction { case acceptAll, rejectAll, withdrawAll, objectAll, save(TcfChoices, atpConsents: Set<Int>) }
struct TcfDecoded {
    var tcString: String; var cmpId: Int; var dayMs: Int64; var policy: Int; var choices: TcfChoices
}
struct TcfEncodingInput {
    var gvl: Gvl; var config: TcfConfig; var choices: TcfChoices; var now: Int64
    var screen: Int; var language: String
}
protocol TcfCodec {
    func encode(_ input: TcfEncodingInput) throws -> TcfDecoded
    func decode(_ tc: String) throws -> TcfDecoded
    func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue]
}
/// Called on the SDK lifecycle queue. Private journal precedes public keys; callbacks happen after commit.
final class TcfLifecycle {
    enum Failure: Error { case notReady, stalePresentation, invalidJournal, unreadable, generationOverflow }
    private let persistence: TcfPersistence
    private let codec: TcfCodec
    private let identity: () -> Int?
    private let tv: Bool
    private let lock = NSRecursiveLock()
    private var journal = TcfJournal()
    private var config: TcfConfig?; private var gvl: Gvl?; private var fetchedAt: Int64?; private var latest: Int?
    private(set) var decision = TcfDecision(status: .dormant)
    private(set) var data: TcData?
    var record: TcfRecord? { journal.record }
    var pendingLogRecord: TcfRecord? { journal.generation == journal.keysCommittedGeneration && journal.record?.logPending == true ? journal.record : nil }
    init(_ persistence: TcfPersistence, codec: TcfCodec, identity: @escaping () -> Int?, tv: Bool = false) {
        self.persistence = persistence; self.codec = codec; self.identity = identity; self.tv = tv
    }
    func refresh(_ config: TcfConfig?, _ gvl: Gvl?, now: Int64, fetchedAt: Int64?, latest: Int?) -> TcfDecision {
        lock.lock(); defer { lock.unlock() }
        self.config = config; self.gvl = gvl; self.fetchedAt = fetchedAt; self.latest = latest
        var corrupt = false
        switch persistence.readPrivate() {
        case .unreadable: return unavailable("private-unreadable")
        case .absent: journal = TcfJournal()
        case let .readable(value):
            do {
                journal = try JSONDecoder().decode(TcfJournal.self, from: Data(value.utf8))
                guard journal.schema == 1, journal.generation >= 0, journal.keysCommittedGeneration >= 0,
                      journal.keysCommittedGeneration <= journal.generation,
                      journal.writtenKeys.allSatisfy({ $0.hasPrefix("IABTCF_") || (tv && $0 == "IABGPP_2_TCString") }), (journal.record?.savedAt ?? 0) >= 0 else { throw Failure.invalidJournal }
            } catch { corrupt = true; journal = TcfJournal() }
        }
        let cmp = identity(); let stored = journal.record
        var decoded: TcfDecoded?
        if let stored { do { decoded = try codec.decode(stored.tcString); guard decoded?.dayMs == stored.savedAt else { throw Failure.invalidJournal } } catch { corrupt = true } }
        let disclosed = config.flatMap { c in gvl.map { Set(LayerModels.initial(c, $0).vendorIds) } } ?? []
        let publishedPolicy = (config?.raw["gvl"] as? [String: Any])?["tcfPolicyVersion"] as? Int
        let policy = [publishedPolicy, gvl?.policy].compactMap { $0 }.max()
        decision = TcfDecider.decide(.init(cmpId: cmp, gdprApplies: config?.gdprApplies,
            gvlVersion: gvl?.policy == policy ? gvl?.version : nil, latestVersion: latest, fetchedAt: fetchedAt, now: now,
            lifetimeDays: config?.lifetimeDays ?? stored?.consentLifetimeDays ?? 395,
            recordValid: corrupt ? false : (stored == nil ? nil : decoded != nil), recordCmpId: decoded?.cmpId,
            policy: policy, recordPolicy: decoded?.policy, disclosed: disclosed,
            storedDisclosed: decoded?.choices.disclosedVendors ?? [], savedAt: stored?.savedAt))
        if !decision.mayWrite { data = nil; return decision }
        if let reason = decision.reason, ["corrupt", "cmp-id", "policy-version", "vendor-scope", "expired"].contains(reason) { journal.record = nil }
        if decision.status == .notReady && decision.reason == nil && stored != nil { data = nil; return decision }
        do {
            let current = try persistence.readPublic()
            let owned = current.keys.filter { $0.hasPrefix("IABTCF_") || (tv && $0 == "IABGPP_2_TCString") }
            let readable = current.compactMapValues { $0 }
            let foreign = cmp != nil && (owned.contains { !journal.writtenKeys.contains($0) } || readable["IABTCF_CmpSdkID"].map { $0 != .integer(cmp!) } == true)
            let next: [String: TcfValue]
            if decision.status == .dormant { next = [:] }
            else if decision.status == .current, let decoded, let config, let gvl {
                next = try codec.keys(decoded, config: config, gvl: gvl, tv: tv, ac: stored?.addtlConsent)
            } else { next = identityKeys(cmp, config?.gdprApplies) }
            try reconcile(next, current: current, foreign: foreign)
        } catch { return unavailable("storage-write") }
        if decision.status == .current, let decoded { data = tcData(decoded) }
        else if cmp != nil, let config { data = .init(tcString: nil, gdprApplies: config.gdprApplies, purposeConsents: [], purposeLegitimateInterests: [], vendorConsents: [], vendorLegitimateInterests: [], specialFeatureOptins: [], disclosedVendors: []) }
        else { data = nil }
        return decision
    }
    func act(_ action: TcfAction, now: Int64, screen: Int, language: String, consentId: String = "") throws -> TcfRecord {
        lock.lock(); defer { lock.unlock() }
        guard let config, let gvl, identity() != nil, (1...2).contains(screen) else { throw Failure.notReady }
        _ = refresh(config, gvl, now: now, fetchedAt: fetchedAt, latest: latest)
        guard decision.status == .current || decision.status == .awaitingAction else { throw Failure.notReady }
        let layer = LayerModels.initial(config, gvl); let disclosed = Set(layer.vendorIds)
        let defaultLi = Set(layer.legitimateInterestVendors.keys)
        var choices = try journal.record.map { try codec.decode($0.tcString).choices } ?? TcfChoices(purposeConsents: [], purposeLegitimateInterests: defaultLi, vendorConsents: [], vendorLegitimateInterests: Set(layer.legitimateInterestVendors.values.flatMap { $0 }), specialFeatureOptins: [], disclosedVendors: disclosed)
        let method: String
        switch action {
        case .acceptAll:
            choices = .init(purposeConsents: Set(layer.consentVendors.keys), purposeLegitimateInterests: defaultLi, vendorConsents: disclosed, vendorLegitimateInterests: disclosed, specialFeatureOptins: Set(layer.specialFeatureIds), disclosedVendors: disclosed); method = "accept_all"
        case .rejectAll, .withdrawAll:
            choices.purposeConsents = []; choices.vendorConsents = []; choices.specialFeatureOptins = []
            if case .rejectAll = action { method = "reject_all" } else { method = "withdraw_all" }
        case .objectAll: choices.purposeLegitimateInterests = []; choices.vendorLegitimateInterests = []; method = "object_all"
        case let .save(selection, _): choices = selection; method = "custom"
        }
        choices.disclosedVendors = disclosed
        let prepared = try prepare(action, choices: choices, method: method, config: config, gvl: gvl, now: now, screen: screen, language: language, consentId: consentId)
        try apply(prepared.record, prepared.keys)
        let (record, encoded) = (prepared.record, prepared.encoded)
        decision = .init(status: .current); data = tcData(encoded)
        return record
    }
    /// True when consent is stored but the choices cannot be shown: the cached GVL is over 7 days old
    /// (or missing) and the device is offline, so refresh's transient not-ready path keeps the keys.
    /// The user can still withdraw then; nothing in this state can grant.
    var withdrawalAvailable: Bool {
        lock.lock(); defer { lock.unlock() }
        return identity() != nil && decision.status == .notReady && decision.reason == nil && decision.mayWrite && journal.record != nil
    }
    /// Withdraws all consent whatever the GVL state. With a presentable GVL this is `act(.withdrawAll)`.
    /// Otherwise the stored choices are re-encoded with every consent, special feature opt-in and
    /// Additional Consent removed (legitimate-interest objections and disclosure scope are kept as
    /// stored) using the cached GVL; the status stays not-ready. With no cached GVL or config no TC
    /// String can be encoded, so the record and every consent key are removed instead (no signal is
    /// no consent) and nil is returned. Never adds a consent, a vendor or a provider.
    func withdraw(now: Int64, screen: Int, language: String, consentId: String = "") throws -> TcfRecord? {
        lock.lock(); defer { lock.unlock() }
        guard identity() != nil, (1...2).contains(screen) else { throw Failure.notReady }
        _ = refresh(config, gvl, now: now, fetchedAt: fetchedAt, latest: latest)
        if decision.status == .current || decision.status == .awaitingAction {
            return try act(.withdrawAll, now: now, screen: screen, language: language, consentId: consentId)
        }
        guard withdrawalAvailable, let stored = journal.record else { throw Failure.notReady }
        var prepared: (record: TcfRecord, keys: [String: TcfValue], encoded: TcfDecoded)?
        if let config, let gvl, var choices = try? codec.decode(stored.tcString).choices {
            choices.purposeConsents = []; choices.vendorConsents = []; choices.specialFeatureOptins = []
            // An encoder that cannot use the cached GVL must not trap the withdrawal: fall back below.
            prepared = try? prepare(.withdrawAll, choices: choices, method: "withdraw_all", config: config, gvl: gvl, now: now, screen: screen, language: language, consentId: consentId)
        }
        if let prepared, prepared.encoded.choices.purposeConsents.isEmpty, prepared.encoded.choices.vendorConsents.isEmpty,
           prepared.encoded.choices.specialFeatureOptins.isEmpty {
            try apply(prepared.record, prepared.keys)
            _ = refresh(config, gvl, now: now, fetchedAt: fetchedAt, latest: latest)
            return prepared.record
        }
        let previous = journal
        journal.record = nil
        do { try reconcile(identityKeys(identity(), config?.gdprApplies), current: persistence.readPublic(), foreign: false, force: true) }
        catch { journal = previous; _ = unavailable("storage-write"); throw error }
        _ = refresh(config, gvl, now: now, fetchedAt: fetchedAt, latest: latest)
        return nil
    }
    private func prepare(_ action: TcfAction, choices: TcfChoices, method: String, config: TcfConfig, gvl: Gvl, now: Int64, screen: Int, language: String, consentId: String) throws -> (record: TcfRecord, keys: [String: TcfValue], encoded: TcfDecoded) {
        let acConfig = config.raw["additionalConsent"] as? [String: Any]
        let providers = acConfig?["enabled"] as? Bool == true ? Set((acConfig?["providerIds"] as? [Int] ?? []).filter { $0 > 0 }) : []
        let old = journal.record?.addtlConsent?.components(separatedBy: "~")
        let oldConsent = Set((old?.count ?? 0) > 1 ? old![1].split(separator: ".").compactMap { Int($0) } : [])
        let consented: Set<Int>
        switch action { case .acceptAll: consented = providers
        case .rejectAll, .withdrawAll: consented = []
        case let .save(_, atp): consented = atp.intersection(providers)
        case .objectAll: consented = oldConsent.intersection(providers) }
        let ac = providers.isEmpty ? nil : "2~\(consented.sorted().map(String.init).joined(separator: "."))~dv.\(providers.subtracting(consented).sorted().map(String.init).joined(separator: "."))"
        let encoded = try codec.encode(.init(gvl: gvl, config: config, choices: choices, now: now, screen: screen, language: language))
        let mapping = (config.raw["purposeMapping"] as? [String: [Int]])?.mapValues(Set.init) ?? TcfDerivedCategories.defaults
        let record = TcfRecord(tcString: encoded.tcString, addtlConsent: ac, savedAt: encoded.dayMs, method: method, consentLifetimeDays: config.lifetimeDays,
            decidedAt: now, consentLanguage: language, consentId: consentId, grantedCategories: TcfDerivedCategories.granted(encoded.choices.purposeConsents, mapping: mapping), consentScreen: screen)
        return (record, try codec.keys(encoded, config: config, gvl: gvl, tv: tv, ac: ac), encoded)
    }
    private func apply(_ record: TcfRecord, _ next: [String: TcfValue]) throws {
        journal.record = record
        do { try reconcile(next, current: persistence.readPublic(), foreign: false, force: true) }
        catch { _ = unavailable("storage-write"); throw error }
    }
    func acknowledgeLog(tcString: String, decidedAt: Int64) throws {
        lock.lock(); defer { lock.unlock() }
        guard let current = journal.record, current.tcString == tcString, current.decidedAt == decidedAt, current.logPending else { return }
        journal.record?.logPending = false
        do { try persist() } catch { journal.record = current; throw error }
    }
    func clear() throws {
        lock.lock(); defer { lock.unlock() }
        var generation = journal.generation
        var written = journal.writtenKeys
        switch persistence.readPrivate() {
        case .unreadable: throw Failure.unreadable
        case let .readable(value):
            // A clear-only lifecycle never refreshed: keep the stored generation moving forward.
            if let stored = try? JSONDecoder().decode(TcfJournal.self, from: Data(value.utf8)) {
                generation = max(generation, stored.generation); written.formUnion(stored.writtenKeys)
            }
        case .absent: break
        }
        let current = try persistence.readPublic()
        // Another CMP's keys are never removed: see TcfClearRule. The private record always goes.
        let removable = TcfClearRule.removable(current, written: written, ours: TcfClearRule.ourIds(identity()), tv: tv)
        journal = TcfJournal(writtenKeys: removable, generation: generation)
        try reconcile([:], current: current, foreign: false, force: true)
        decision = .init(status: .dormant); data = nil
    }
    /// For an app with TCF off: it never decides, encodes or writes a key, but the explicit
    /// `clearTcfKeys()` reset must still remove the owned keys a previous TCF-on run left behind.
    static func clearOnly(_ persistence: TcfPersistence, tv: Bool) -> TcfLifecycle {
        TcfLifecycle(persistence, codec: ClearOnlyCodec(), identity: { nil }, tv: tv)
    }
    private struct ClearOnlyCodec: TcfCodec {
        func encode(_ input: TcfEncodingInput) throws -> TcfDecoded { throw Failure.notReady }
        func decode(_ tc: String) throws -> TcfDecoded { throw Failure.notReady }
        func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] { throw Failure.notReady }
    }
    private func reconcile(_ next: [String: TcfValue], current: [String: TcfValue?], foreign: Bool, force: Bool = false) throws {
        let plan = try KeyWritePlan.make(journal.writtenKeys, next, publicKeys: Set(current.keys), foreign: foreign, tv: tv)
        // A wrongly typed value counts as present for removal but never equals a value we write.
        let readable = current.compactMapValues { $0 }
        let changed = force || plan.remove.contains { current.keys.contains($0) } || next.contains { readable[$0.key] != $0.value } || journal.keysCommittedGeneration != journal.generation
        if !changed { try persist(); return }
        guard journal.generation < Int64.max else { throw Failure.generationOverflow }
        journal.generation += 1; journal.writtenKeys = Set(next.keys)
        try persist()
        try persistence.commitPublic(plan)
        let pending = journal
        journal.keysCommittedGeneration = journal.generation
        do { try persist() } catch { journal = pending; throw error }
    }
    private func persist() throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try persistence.writePrivate(String(decoding: encoder.encode(journal), as: UTF8.self))
    }
    private func unavailable(_ reason: String) -> TcfDecision {
        data = nil; decision = .init(status: .notReady, reason: reason, mayWrite: false); return decision
    }
    private func identityKeys(_ cmp: Int?, _ gdpr: Bool?) -> [String: TcfValue] {
        guard let cmp else { return [:] }
        var result: [String: TcfValue] = ["IABTCF_CmpSdkID": .integer(cmp), "IABTCF_CmpSdkVersion": .integer(CmpIdentity.COOKIEBEAM_CMP_VERSION)]
        if let gdpr { result["IABTCF_gdprApplies"] = .integer(gdpr ? 1 : 0) }
        return result
    }
    private func tcData(_ decoded: TcfDecoded) -> TcData {
        let c = decoded.choices
        return .init(tcString: decoded.tcString, gdprApplies: true, purposeConsents: c.purposeConsents, purposeLegitimateInterests: c.purposeLegitimateInterests, vendorConsents: c.vendorConsents, vendorLegitimateInterests: c.vendorLegitimateInterests, specialFeatureOptins: c.specialFeatureOptins, disclosedVendors: c.disclosedVendors)
    }
}
