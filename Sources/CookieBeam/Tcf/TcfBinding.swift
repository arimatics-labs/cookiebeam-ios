import Foundation
/// Internal facade binding. Category methods never call act. Network calls do not hold the state lock.
///
/// `presentationSnapshot()` is read from the main thread, so it never takes the binding lock: it
/// reads the snapshot published at the end of each mutation (under its own short lock) and only
/// compares clocks. The revision is derived from the content shown, so back-to-back `configure()`
/// and `refresh()` calls with unchanged content keep an open layer's choice committable.
final class TcfBinding: @unchecked Sendable {
    private let options: CookieBeamOptions
    private let tcfOptions: TcfOptions
    private let api: ConsentApi
    private let cacheDirectory: URL
    private let clock: () -> Int64
    private let identityResolver: (MobileConfig?) -> Int?
    private let lock = NSRecursiveLock()
    private var configurationUsable = false
    private var mobile: MobileConfig?
    private var tcf: TcfConfig?
    private var tcfText = ""
    /// Published per mutation; main-thread readers only compare clocks against it.
    private struct Published {
        let snapshot: TcfPresentationSnapshot; let gvl: GvlSnapshot; let savedAt: Int64?; let lifetimeDays: Int
        func usable(_ now: Int64) -> Bool {
            guard gvl.usable(now) else { return false }
            guard let savedAt else { return true }
            return savedAt <= now && now - savedAt < Int64(lifetimeDays) * 86400000
        }
    }
    private let publishLock = NSLock()
    private var published: Published?
    private var repository: GvlRepository?
    private var scope: String?
    private var epoch: UInt64 = 0
    private var lifecycle: TcfLifecycle!
    var decision: TcfDecision { locked { configurationUsable ? lifecycle.decision : .init(status: .notReady, reason: "configuration-unusable", mayWrite: false) } }
    var pendingLogRecord: TcfRecord? { locked { lifecycle.pendingLogRecord } }
    var record: TcfRecord? { locked { lifecycle.record } }
    func drainPendingLog(_ write: (TcfRecord) throws -> Bool) throws {
        try locked {
            guard configurationUsable, let pending = lifecycle.pendingLogRecord else { return }
            if try write(pending) { try lifecycle.acknowledgeLog(tcString: pending.tcString, decidedAt: pending.decidedAt) }
        }
    }
    var data: TcData? { locked { configurationUsable ? lifecycle.data : nil } }
    var mapping: [String: Set<Int>] {
        locked {
            guard let raw = tcf?.raw["purposeMapping"] as? [String: Any] else { return TcfDerivedCategories.defaults }
            return raw.mapValues { Set(($0 as? [Int] ?? []).filter { (1...11).contains($0) }) }
        }
    }
    init(options: CookieBeamOptions, tcfOptions: TcfOptions, api: ConsentApi, persistence: TcfPersistence,
         cacheDirectory: URL, clock: @escaping () -> Int64, codec: TcfCodec, tv: Bool = false,
         identityResolver: ((MobileConfig?) -> Int?)? = nil) {
        self.options = options; self.tcfOptions = tcfOptions; self.api = api; self.cacheDirectory = cacheDirectory; self.clock = clock
        self.identityResolver = identityResolver ?? { config in CmpIdentity.resolve(options.publicBannerId, config?.environment.slug ?? options.environment, config?.environment.isProduction ?? true, tv: tv || CmpIdentity.isTelevision) }
        lifecycle = TcfLifecycle(persistence, codec: codec, identity: { [weak self] in
            guard let self else { return nil }
            return self.mobile != nil && self.tcf == nil ? nil : self.identityResolver(self.mobile)
        }, tv: tv)
    }
    func suspend() { locked { configurationUsable = false; epoch &+= 1; publish() } }

    func configure(_ config: MobileConfig?, body: String?) throws {
        try locked {
            // The previous snapshot stays published until this call publishes its successor: a
            // main-thread reader never sees a transient "nothing presentable" mid-configure (it
            // would close an open layer). Commits are re-validated under the lock regardless.
            defer { publish() }
            configurationUsable = false
            epoch &+= 1; mobile = config
            let root = body.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let raw = (root?["tcf"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            tcfText = raw.map { String(decoding: $0, as: UTF8.self) } ?? ""
            tcf = raw == nil ? nil : TcfConfig.parse(tcfText)
            if let config, config.banner.publicId != options.publicBannerId { throw TcfLifecycle.Failure.notReady }
            if let config, tcf != nil {
                let cacheScope = config.version.configHash + "-" + config.language.resolved
                let context = options.publicBannerId + "/" + config.environment.slug
                guard context.range(of: "^[A-Za-z0-9_-]{1,80}/[A-Za-z0-9_-]{1,80}$", options: .regularExpression) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
                let nextScope = context + "/" + cacheScope
                if scope != nextScope {
                    let cache = try GvlDiskCache(directory: cacheDirectory.appendingPathComponent(context), scope: cacheScope)
                    repository = GvlRepository(load: cache.load, save: cache.save); scope = nextScope
                    if let text = tcfOptions.bundledSnapshot, let candidate = try? JSONDecoder().decode(GvlSnapshot.self, from: Data(text.utf8)) {
                        _ = repository?.acceptBundled(candidate, now: clock())
                    }
                }
                if let version = (tcf?.raw["gvl"] as? [String: Any])?["vendorListVersion"] as? Int { repository?.observeLatest(version) }
            }
            configurationUsable = true
            evaluate()
        }
    }
    func refresh() async {
        let pending: (UInt64, GvlRepository, String, String?)? = locked {
            guard configurationUsable else { return nil }
            guard identityResolver(mobile) != nil, tcf?.gdprApplies == true, let repository,
                  let path = (tcf?.raw["gvl"] as? [String: Any])?["url"] as? String else { evaluate(); publish(); return nil }
            return (epoch, repository, path, repository.state()?.etag)
        }
        guard let pending else { return }
        do {
            let response = try await api.fetchTcfGvl(path: pending.2, etag: pending.3)
            locked {
                guard epoch == pending.0 else { return } // stale config fetch cannot overwrite the new selection
                pending.1.refresh(clock()) { _ in
                    switch response {
                    case let .fetched(body, etag): return .fetched(body: body, etag: etag)
                    case .notModified: return .notModified
                    case .notFound: throw GvlRepository.Failure.invalidResponse
                    }
                }
                evaluate()
                publish()
            }
        } catch { locked { if epoch == pending.0 { evaluate(); publish() } } }
    }
    /// Lock-free with respect to the binding: the snapshot published by the last mutation, while it
    /// is still usable now.
    func presentationSnapshot() -> TcfPresentationSnapshot? {
        publishLock.lock(); let current = published; publishLock.unlock()
        guard let current, current.usable(clock()) else { return nil }
        return current.snapshot
    }
    func act(_ action: TcfAction, screen: Int, language: String, consentId: String = "", expectedRevision: String? = nil) throws -> TcfRecord {
        try locked {
            guard configurationUsable else { throw TcfLifecycle.Failure.notReady }
            evaluate()
            publish()
            defer { publish() }
            guard let displayed = presentationSnapshot() else { throw TcfLifecycle.Failure.notReady }
            if let expectedRevision, displayed.revision != expectedRevision { throw TcfLifecycle.Failure.stalePresentation }
            return try lifecycle.act(action, now: clock(), screen: screen, language: displayed.displayLanguage, consentId: consentId)
        }
    }
    /// Published framing copy, readable without a presentation snapshot (the withdrawal-only dialog).
    var copy: [String: String] { locked { (tcf?.raw["copy"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String } } }
    /// True only when stored consent exists but no layer can be shown (cached GVL over 7 days old or
    /// missing, device offline). Re-evaluates against the clock, like an action does.
    func withdrawalOnlyAvailable() -> Bool {
        locked {
            guard configurationUsable, presentationSnapshot() == nil else { return false }
            evaluate()
            publish()
            return presentationSnapshot() == nil && lifecycle.withdrawalAvailable
        }
    }
    /// Withdraw all consent in any GVL state; see `TcfLifecycle.withdraw`. Never grants.
    func withdraw(screen: Int, consentId: String = "") throws -> TcfRecord? {
        try locked {
            guard configurationUsable else { throw TcfLifecycle.Failure.notReady }
            evaluate()
            publish()
            defer { publish() }
            let language = presentationSnapshot()?.displayLanguage ?? lifecycle.record?.consentLanguage ?? "en"
            return try lifecycle.withdraw(now: clock(), screen: screen, language: language, consentId: consentId)
        }
    }
    func clear() throws { try locked { defer { publish() }; try lifecycle.clear() } }
    private func evaluate() {
        let snapshot = repository?.state()
        let gvl = snapshot.flatMap { try? Gvl.parse($0.body) }
        _ = lifecycle.refresh(tcf, gvl, now: clock(), fetchedAt: snapshot?.fetchedAt, latest: snapshot?.latestKnownVersion)
    }
    /// Called with the binding lock held at the end of every mutation.
    private func publish() {
        let next = build()
        publishLock.lock(); published = next; publishLock.unlock()
    }
    private func build() -> Published? {
        guard configurationUsable, decision.status == .awaitingAction || decision.status == .current,
              let config = tcf, let state = repository?.state(), let gvl = try? Gvl.parse(state.body) else { return nil }
        let rawLanguage = gvl.raw["language"] as? String ?? "en"
        let language = rawLanguage.range(of: "\\A[a-zA-Z]{2}\\z", options: .regularExpression) == nil ? "en" : rawLanguage.lowercased()
        let stored = lifecycle.record
        let parts = stored?.addtlConsent?.components(separatedBy: "~") ?? []
        let providers = Set(parts.count > 1 ? parts[1].split(separator: ".").compactMap { Int($0) }.filter { $0 > 0 } : [])
        let data = lifecycle.data
        // Content-derived: an unchanged presentation keeps its revision across back-to-back
        // configure()/refresh() calls, so a choice made on it is never rejected as stale.
        let revision = StableDigest.hex(tcfText, state.body, language, String(describing: decision.status),
            String(describing: data?.gdprApplies), stored?.tcString ?? "", stored.map { String($0.decidedAt) } ?? "",
            stored?.method ?? "", stored?.addtlConsent ?? "", providers.sorted().map(String.init).joined(separator: "."))
        guard let snapshot = try? TcfPresentationSnapshot(revision: revision, config: config, gvl: gvl, displayLanguage: language,
            tcData: data, additionalConsentProviderIds: providers) else { return nil }
        return Published(snapshot: snapshot, gvl: state, savedAt: stored?.savedAt, lifetimeDays: config.lifetimeDays)
    }
    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try body()
    }
}
