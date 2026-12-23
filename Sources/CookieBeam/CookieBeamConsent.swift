import Foundation

public enum CookieBeamSdk {
    /// Sent as `sdkVersion` on the consent log.
    public static let version = "0.2.0-rc.1"
}

/// `platform` values accepted by `POST /api/v1/consent/log`.
public enum Platform: String, CaseIterable, Sendable {
    case android = "android"
    case ios = "ios"
    case reactNative = "react-native"
    case flutter = "flutter"
    case web = "web"

    public var wireName: String { rawValue }
}

/// Where a choice was made; sent as `collectionMethod` on the consent log.
public enum ConsentSource: String, CaseIterable, Sendable {
    /// The first layer (banner).
    case banner = "banner"
    /// The preferences screen.
    case preferences = "preferences"
    /// Set programmatically, for example from the app's own settings screen.
    case api = "api"

    public var wireName: String { rawValue }
}

/// Options for ``CookieBeamConsent``.
public struct CookieBeamOptions: Equatable, Sendable {
    /// The public banner id from the dashboard's install page.
    public let publicBannerId: String
    /// Environment slug; `production` unless you test against another one.
    public let environment: String
    /// Preferred language tag (for example `Locale.preferredLanguages.first`); nil lets the
    /// server use the default language.
    public let language: String?
    public let platform: Platform
    public let sdkVersion: String
    /// Ask the consent log for a signed receipt of each choice (see
    /// ``CookieBeamConsent/lastReceipt()``). Needs an API key.
    public let requestReceipts: Bool
    /// The `https://` origin of one of the banner's domains to bind receipts to; nil uses the
    /// banner's primary domain.
    public let receiptAudience: String?

    public init(
        publicBannerId: String,
        environment: String = "production",
        language: String? = nil,
        platform: Platform = .ios,
        sdkVersion: String = CookieBeamSdk.version,
        requestReceipts: Bool = false,
        receiptAudience: String? = nil
    ) {
        self.publicBannerId = publicBannerId
        self.environment = environment
        self.language = language
        self.platform = platform
        self.sdkVersion = sdkVersion
        self.requestReceipts = requestReceipts
        self.receiptAudience = receiptAudience
    }
}

/// What the app should apply right now.
public struct EffectiveConsent: Equatable, Sendable {
    /// Categories that may run.
    public let grantedCategories: Set<String>
    /// Consent Mode v2 state for Firebase / Google SDKs (see ``ConsentModeState/toFirebaseConsent()``).
    public let consentMode: ConsentModeState
    /// The stored decision, if any (may be stale; see ``decision``).
    public let state: ConsentState?
    public let decision: BannerDecision

    public init(grantedCategories: Set<String>, consentMode: ConsentModeState, state: ConsentState?, decision: BannerDecision) {
        self.grantedCategories = grantedCategories
        self.consentMode = consentMode
        self.state = state
        self.decision = decision
    }
}

public enum CookieBeamConsentError: Error, Equatable, CustomStringConvertible {
    /// A method that needs the config was called before a successful ``CookieBeamConsent/refresh()``.
    case notRefreshed
    case tcfAlreadyEnabled
    /// Neither a fresh nor a cached config is available.
    case configUnavailable(reason: String)

    public var description: String {
        switch self {
        case .tcfAlreadyEnabled: return "TCF is already enabled in this process"
        case .notRefreshed: return "Call refresh() before using CookieBeamConsent"
        case let .configUnavailable(reason): return reason
        }
    }
}

/// Handle returned by ``CookieBeamConsent/addListener(_:)``.
public struct ConsentListenerToken: Hashable, Sendable {
    fileprivate let id: UUID
}

/// Entry point of the SDK.
///
/// Headless by design: it fetches the published config, decides whether consent must be asked,
/// stores the decision, logs it to CookieBeam and reports the Consent Mode v2 state. Your UI (or
/// `CookieBeamUI.ConsentSheet`) renders ``config``'s texts and categories and calls
/// ``acceptAll()``, ``rejectAll()`` or ``save(_:)``.
///
/// ```swift
/// let consent = CookieBeamConsent.create(
///     options: CookieBeamOptions(publicBannerId: "PUBLIC_BANNER_ID",
///                                language: Locale.preferredLanguages.first),
///     apiKey: consentWriteKey   // consent:write only; nil disables logging
/// )
/// consent.addListener { effective in applyConsent(effective) }
/// let effective = try await consent.refresh()
/// if effective.decision.needsBanner { showConsentSheet() }
/// ```
///
/// The class is thread-safe. Listeners run on the task that caused the change; hop to the main
/// actor before touching UI.
public final class CookieBeamConsent: @unchecked Sendable {
    public let options: CookieBeamOptions
    private let storage: ConsentStorage
    private let api: ConsentApi
    private let clock: () -> Int64
    private let newConsentId: () -> String
    private let keys: StorageKeys
    private let lock = NSLock()
    private var tcfBinding: TcfBinding?
    package func installTcfPlatform(persistence: TcfPersistence, cacheDirectory: URL, tv: Bool = false) throws {
        guard tcfSession?.options.enabled == true else {
            // TCF off: nothing decides or writes, and installing never clears anything. Only the
            // explicit clearTcfKeys() reset reaches the keys, so it cannot report a false success.
            let lifecycle = TcfLifecycle.clearOnly(persistence, tv: tv)
            locked { if removeTcfKeys == nil { removeTcfKeys = { try lifecycle.clear() } } }
            return
        }
        #if canImport(JavaScriptCore)
        let codec = SystemTcfCodec(environment: { [weak self] in
            guard let self else { return [:] }
            let config = self.config ?? self.cachedConfig()
            return ["publicBannerId": self.options.publicBannerId, "slug": config?.environment.slug ?? self.options.environment,
                    "isProduction": config?.environment.isProduction ?? true]
        }, tv: tv)
        try installTcfBinding(TcfBinding(options: options, tcfOptions: tcfSession!.options, api: api, persistence: persistence,
            cacheDirectory: cacheDirectory, clock: clock, codec: codec, tv: tv))
        #else
        throw CookieBeamConsentError.configUnavailable(reason: "Native TCF system engine unavailable")
        #endif
    }
    func installTcfBinding(_ binding: TcfBinding) throws {
        guard tcfSession?.options.enabled == true else { return }
        try locked {
            guard tcfBinding == nil else { throw CookieBeamConsentError.tcfAlreadyEnabled }
            tcfBinding = binding
            removeTcfKeys = { try binding.clear() }
        }
        do { try binding.configure(config ?? cachedConfig(), body: storage.get(keys.config)) }
        catch { applyTcfState(.notReady, data: nil); throw error }
        try syncTcfBinding(binding)
    }
    private func syncTcfBinding(_ binding: TcfBinding) throws {
        let mapping = binding.mapping; let decision = binding.decision; let data = binding.data
        locked { tcfPurposeMapping = mapping }
        applyTcfState(decision.status, data: data)
        try enqueueTcfLog(binding)
    }
    /// Package-only action bridge for the SDK-owned native screens; never a public app setter.
    package func tcfPresentationSnapshot() -> TcfPresentationSnapshot? { locked { tcfBinding }?.presentationSnapshot() }
    /// Host-provided settings route shown in the withdrawal notice; read-only for the native screens.
    package var tcfPrivacyChoicesLocation: String? { tcfSession?.options.privacyChoicesLocation }

    package func commitTcfAction(_ action: TcfAction, screen: Int, expectedRevision: String? = nil) async throws {
        guard storage.supportsDurableWrites else { throw ConsentStorageDurabilityError.unsupported }
        guard let binding = locked({ tcfBinding }) else { throw CookieBeamConsentError.configUnavailable(reason: "Native TCF platform is not installed") }
        let config = try requireConfig()
        let priorId = binding.record?.consentId
        let id = (priorId?.isEmpty == false ? priorId : nil) ?? storedState()?.consentId ?? newConsentId()
        do { _ = try binding.act(action, screen: screen, language: config.language.resolved, consentId: id, expectedRevision: expectedRevision) }
        catch { applyTcfState(binding.decision.status, data: binding.data); throw error }
        try syncTcfBinding(binding)
        await flushPendingLog()
    }
    /// True when stored TCF consent exists but the choices cannot be shown (cached GVL over 7 days
    /// old or missing, device offline). The native UI then offers withdrawal only.
    package var tcfWithdrawalOnlyAvailable: Bool { locked({ tcfBinding })?.withdrawalOnlyAvailable() ?? false }
    /// Published TCF framing copy, for screens that have no presentation snapshot.
    package var tcfCopy: [String: String] { locked({ tcfBinding })?.copy ?? [:] }
    /// Package-only bridge for the SDK-owned withdrawal: the user can always withdraw, whatever
    /// the GVL state, and nothing on this path can grant.
    package func withdrawTcfConsent() async throws {
        guard storage.supportsDurableWrites else { throw ConsentStorageDurabilityError.unsupported }
        guard let binding = locked({ tcfBinding }) else { throw CookieBeamConsentError.configUnavailable(reason: "Native TCF platform is not installed") }
        let priorId = binding.record?.consentId
        let id = (priorId?.isEmpty == false ? priorId : nil) ?? storedState()?.consentId ?? newConsentId()
        do { _ = try binding.withdraw(screen: 2, consentId: id) }
        catch { applyTcfState(binding.decision.status, data: binding.data); throw error }
        try syncTcfBinding(binding)
        await flushPendingLog()
    }
    private func enqueueTcfLog(_ binding: TcfBinding) throws {
        guard let config = config ?? cachedConfig() else { return }
        try binding.drainPendingLog { record in
            let choices = Dictionary(uniqueKeysWithValues: config.categories.map { ($0.id, $0.required || record.grantedCategories.contains($0.id)) })
            let method = record.method == "accept_all" ? "accept_all" : (["reject_all", "withdraw_all"].contains(record.method) ? "accept_necessary" : "consent_changed")
            let request = ConsentLogRequest(bannerId: config.banner.id, consentChoices: choices, language: record.consentLanguage,
                timestamp: Self.iso8601(record.decidedAt), platform: options.platform.wireName, sdkVersion: options.sdkVersion,
                consentId: record.consentId.isEmpty ? nil : record.consentId, method: method,
                collectionMethod: record.consentScreen == 1 ? "banner" : "preferences",
                receipt: options.requestReceipts ? true : nil, receiptAudience: options.requestReceipts ? options.receiptAudience : nil,
                tcf: .init(tcString: record.tcString, addtlConsent: record.addtlConsent, environment: config.environment.slug))
            // Stable per record, so a re-enqueue after a crash before acknowledgement is the same log.
            // The server scopes keys per API key, which every install shares, so the per-install
            // consentId keeps two installs with the same choice in the same millisecond apart.
            try enqueuePendingLog(PendingLog(id: Self.tcfLogKey(record), request: request), durable: true)
            return true
        }
    }
    static func tcfLogKey(_ record: TcfRecord) -> String {
        StableDigest.hex("tcf", record.consentId, record.tcString, String(record.decidedAt))
    }
    private var tcfSession: TcfSession?
    private var tcContinuations: [UUID: AsyncStream<TcData?>.Continuation] = [:]
    private var tcfContinuations: [UUID: AsyncStream<TcfStatus>.Continuation] = [:]
    var removeTcfKeys: (() throws -> Void)?
    var tcfPurposeMapping = TcfDerivedCategories.defaults
    public var tcfStatus: TcfStatus { locked { tcfSession?.status ?? .dormant } }
    public var tcData: TcData? { locked { tcfSession?.data } }
    public var tcDataUpdates: AsyncStream<TcData?> {
        AsyncStream { continuation in
            let id = UUID()
            let current = locked { tcContinuations[id] = continuation; return tcfSession?.data }
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in self?.locked { self?.tcContinuations.removeValue(forKey: id) } }
        }
    }
    public var tcfStatusUpdates: AsyncStream<TcfStatus> {
        AsyncStream { continuation in
            let id = UUID()
            let current = locked { tcfContinuations[id] = continuation; return tcfSession?.status ?? .dormant }
            continuation.yield(current)
            continuation.onTermination = { [weak self] _ in self?.locked { self?.tcfContinuations.removeValue(forKey: id) } }
        }
    }
    public func clearTcfKeys() throws {
        // Execute platform storage outside the state lock; publish only after successful removal.
        let remove = locked { removeTcfKeys }
        if let remove { try remove() }
        else if tcfStatus != .dormant { throw CookieBeamConsentError.configUnavailable(reason: "Native TCF key writer is not ready") }
        applyTcfState(.dormant, data: nil)
    }
    func applyTcfState(_ status: TcfStatus, data: TcData?) {
        let callbacks = locked { () -> ([AsyncStream<TcfStatus>.Continuation], [AsyncStream<TcData?>.Continuation]) in
            tcfSession?.update(status, data: data)
            return (Array(tcfContinuations.values), Array(tcContinuations.values))
        }
        for continuation in callbacks.0 { continuation.yield(status) }
        for continuation in callbacks.1 { continuation.yield(data) }
        if config != nil { _ = try? notifyListeners() }
    }
    deinit {
        for continuation in tcContinuations.values { continuation.finish() }
        for continuation in tcfContinuations.values { continuation.finish() }
        tcfSession?.close()
    }
    private var currentConfig: MobileConfig?
    private var listeners: [(id: UUID, callback: (EffectiveConsent) -> Void)] = []
    private var failureListeners: [(id: UUID, callback: (CookieBeamConsentError) -> Void)] = []

    /// - Parameters:
    ///   - clock: milliseconds since 1970 (tests pin it).
    ///   - newConsentId: generator for the per-device consent id.
    public init(
        options: CookieBeamOptions,
        storage: ConsentStorage,
        api: ConsentApi,
        clock: @escaping () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded()) },
        newConsentId: @escaping () -> String = { UUID().uuidString.lowercased() }
    ) {
        self.options = options
        self.storage = storage
        self.api = api
        self.clock = clock
        self.newConsentId = newConsentId
        self.keys = StorageKeys(publicBannerId: options.publicBannerId, environment: options.environment)
    }

    /// Opt-in initializer preserves the existing nonthrowing category-only initializer.
    /// A second enabled instance fails before any storage is touched.
    public convenience init(options: CookieBeamOptions, storage: ConsentStorage, api: ConsentApi, tcf: TcfOptions,
                            clock: @escaping () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }) throws {
        let session = try TcfSession(tcf)
        self.init(options: options, storage: storage, api: api, clock: clock)
        self.tcfSession = session
    }

    /// Creates an instance talking to CookieBeam over HTTPS.
    ///
    /// - Parameters:
    ///   - storage: defaults to ``KeychainConsentStorage``.
    ///   - apiKey: a key with only the `consent:write` scope, or nil to skip consent logging.
    public static func create(
        options: CookieBeamOptions,
        storage: ConsentStorage? = nil,
        apiKey: String? = nil,
        baseUrl: String = HttpConsentApi.defaultBaseUrl
    ) -> CookieBeamConsent {
        CookieBeamConsent(
            options: options,
            storage: storage ?? defaultStorage(),
            api: HttpConsentApi(baseUrl: baseUrl, apiKey: apiKey)
        )
    }

    private static func defaultStorage() -> ConsentStorage {
        #if canImport(Security)
        return KeychainConsentStorage()
        #else
        return UserDefaultsConsentStorage()
        #endif
    }

    /// The last fetched (or cached) config; nil before the first successful ``refresh()``.
    public var config: MobileConfig? { locked { currentConfig } }

    /// Adds a change listener. Remove it with ``removeListener(_:)``.
    @discardableResult
    public func addListener(_ listener: @escaping (EffectiveConsent) -> Void) -> ConsentListenerToken {
        let id = UUID()
        locked { listeners.append((id: id, callback: listener)) }
        return ConsentListenerToken(id: id)
    }

    /// Adds a change listener that is also told about failed refreshes (see
    /// ``addConfigUnavailableListener(_:)``). ``removeListener(_:)`` with the returned token
    /// removes both callbacks.
    @discardableResult
    public func addListener(
        _ listener: @escaping (EffectiveConsent) -> Void,
        onConfigUnavailable: @escaping (CookieBeamConsentError) -> Void
    ) -> ConsentListenerToken {
        let id = UUID()
        locked {
            listeners.append((id: id, callback: listener))
            failureListeners.append((id: id, callback: onConfigUnavailable))
        }
        return ConsentListenerToken(id: id)
    }

    /// Adds a listener told when ``refresh()`` fails because no config is available, on the
    /// calling task, before the error is thrown. ``fallbackConsentMode()`` says what to apply
    /// meanwhile. Remove it with ``removeListener(_:)``.
    @discardableResult
    public func addConfigUnavailableListener(_ listener: @escaping (CookieBeamConsentError) -> Void) -> ConsentListenerToken {
        let id = UUID()
        locked { failureListeners.append((id: id, callback: listener)) }
        return ConsentListenerToken(id: id)
    }

    /// Removes the change and failed-refresh callbacks registered under `token`.
    public func removeListener(_ token: ConsentListenerToken) {
        locked {
            listeners.removeAll { $0.id == token.id }
            failureListeners.removeAll { $0.id == token.id }
        }
    }

    /// Fetches the config (revalidating the cached copy with its ETag), falls back to the cached
    /// config when offline, applies a hidden region's auto-grant, retries an unsent consent log
    /// and notifies listeners.
    ///
    /// - Throws: ``CookieBeamConsentError/configUnavailable(reason:)`` when there is neither a
    ///   fresh nor a cached config. Failed-refresh listeners are told first.
    @discardableResult
    public func refresh() async throws -> EffectiveConsent {
        let config: MobileConfig
        do {
            config = try await loadConfig()
        } catch let error as CookieBeamConsentError {
            if let binding = locked({ tcfBinding }) { binding.suspend(); applyTcfState(.notReady, data: nil) }
            let callbacks = locked { failureListeners.map { $0.callback } }
            for callback in callbacks { callback(error) }
            throw error
        }
        locked { currentConfig = config }
        if let binding = locked({ tcfBinding }) {
            do { try binding.configure(config, body: storage.get(keys.config)) }
            catch { applyTcfState(.notReady, data: nil); throw error }
            try syncTcfBinding(binding)
            await binding.refresh()
            try syncTcfBinding(binding)
        } else if tcfSession?.options.enabled == true,
                  CmpIdentity.resolve(options.publicBannerId, config.environment.slug, config.environment.isProduction) != nil {
            applyTcfState(.notReady, data: nil)
        }
        locked { applyHiddenRegionGrant(config) }
        await flushPendingLog()
        return try notifyListeners()
    }

    /// The decision for the current config; requires a prior ``refresh()``.
    public func bannerDecision() throws -> BannerDecision {
        ConsentDecider.evaluate(try requireConfig(), stored: storedState(), now: clock())
    }

    /// Categories and Consent Mode to apply now; requires a prior ``refresh()``.
    public func effectiveConsent() throws -> EffectiveConsent {
        try effectiveConsent(requireConfig())
    }

    /// Consent Mode to apply while no config is loaded (before the first ``refresh()`` completes,
    /// or after it failed): the stored state's Consent Mode when it is still current under the
    /// last known config (loaded, else cached), otherwise every key denied. Unlike
    /// ``effectiveConsent()`` it needs no prior ``refresh()`` and makes no network call.
    ///
    /// Google SDKs such as Firebase Analytics persist the last consent they were given, so
    /// without this a grant from an earlier launch would outlive an expired, revised or missing
    /// decision until a refresh succeeds.
    public func fallbackConsentMode() -> ConsentModeState {
        if tcfStatus != .dormant && tcfStatus != .notApplicable, let config = config {
            return effectiveConsent(config).consentMode
        }
        let loaded: MobileConfig? = locked { currentConfig }
        let config = loaded ?? cachedConfig()
        let stored = storedState()
        let now = clock()
        if let config = config, let stored = stored, ConsentDecider.isCurrent(config, stored: stored, now: now) {
            let reason = ConsentDecider.evaluate(config, stored: stored, now: now).reason
            if reason == .upToDate || reason == .newCategories || reason == .hiddenRegion {
                return effectiveConsent(config).consentMode
            }
        }
        var denied: [ConsentModeKey: Bool] = [:]
        for key in ConsentModeKey.allCases { denied[key] = false }
        return ConsentModeState(enabled: config?.consentMode.enabled ?? true, values: denied)
    }

    private func effectiveConsent(_ config: MobileConfig) -> EffectiveConsent {
        let stored = storedState()
        let now = clock()
        let tcf = locked { (tcfSession?.status ?? .dormant, tcfSession?.data, tcfPurposeMapping) }
        let activeTcf = tcf.0 != .dormant && tcf.0 != .notApplicable
        let granted: Set<String>
        if activeTcf {
            granted = config.requiredCategoryIds.union(tcf.0 == .current ? TcfDerivedCategories.granted(tcf.1?.purposeConsents ?? [], mapping: tcf.2) : [])
        } else {
            granted = ConsentDecider.effectiveGrantedCategories(config, stored: stored, now: now)
        }
        let decision = ConsentDecider.evaluate(config, stored: stored, now: now)
        // Before any choice in an opt-in region the web runtime keeps the Consent Mode default
        // (which may carry explicit regional defaults); otherwise the state follows the granted
        // categories.
        let consentMode: ConsentModeState
        if activeTcf {
            consentMode = ConsentModeMapper.forCategories(config, granted: granted)
        } else if decision.needsBanner && config.regional.consentModel == .optIn &&
            (stored == nil || decision.reason != .newCategories) {
            consentMode = config.consentMode.defaults
        } else {
            consentMode = ConsentModeMapper.forCategories(config, granted: granted)
        }
        return EffectiveConsent(grantedCategories: granted, consentMode: consentMode, state: stored, decision: decision)
    }

    public func isGranted(_ categoryId: String) throws -> Bool {
        try effectiveConsent().grantedCategories.contains(categoryId)
    }

    /// The persisted decision, or nil.
    public func storedState() -> ConsentState? {
        ConsentState.fromJson(storage.get(keys.state))
    }

    /// Grants every category. `source` is recorded as the collection method.
    @discardableResult
    public func acceptAll(source: ConsentSource = .banner) async throws -> ConsentState {
        let config = try requireConfig()
        var choices: [String: Bool] = [:]
        for category in config.categories { choices[category.id] = true }
        return await record(choices, method: .acceptAll, source: source, config: config)
    }

    /// Grants only the required categories. `source` is recorded as the collection method.
    @discardableResult
    public func rejectAll(source: ConsentSource = .banner) async throws -> ConsentState {
        let config = try requireConfig()
        var choices: [String: Bool] = [:]
        for category in config.categories { choices[category.id] = category.required }
        return await record(choices, method: .rejectAll, source: source, config: config)
    }

    /// Saves a custom selection. Categories missing from `choices` are denied, unknown ids are
    /// ignored and required categories are always granted.
    @discardableResult
    public func save(_ choices: [String: Bool], source: ConsentSource = .preferences) async throws -> ConsentState {
        let config = try requireConfig()
        var normalized: [String: Bool] = [:]
        for category in config.categories { normalized[category.id] = category.required || choices[category.id] == true }
        let method: ConsentMethod
        if normalized.values.allSatisfy({ $0 }) {
            method = .acceptAll
        } else if config.categories.allSatisfy({ normalized[$0.id] == $0.required }) {
            method = .rejectAll
        } else {
            method = .custom
        }
        return await record(normalized, method: method, source: source, config: config)
    }

    /// The receipt of the last consent record the server signed, if receipts are enabled.
    public func lastReceipt() -> ConsentReceipt? {
        guard let json = storage.get(keys.receipt) else { return nil }
        return try? JSONDecoder().decode(ConsentReceipt.self, from: Data(json.utf8))
    }

    /// Forgets the stored decision on this device (for example after a data deletion request).
    public func reset() {
        let hasConfig: Bool = locked {
            storage.remove(keys.state)
            storage.remove(keys.pendingLog)
            storage.remove(keys.receipt)
            return currentConfig != nil
        }
        if hasConfig { _ = try? notifyListeners() }
    }

    /// Sends the unsent consent logs, oldest first, each with its idempotency key. Stops at the first
    /// retryable failure and keeps it and later ones for the next refresh. Also stops when durable
    /// storage can't drop a sent log from the queue. Returns the last outcome, or nil when nothing
    /// was pending.
    @discardableResult
    public func flushPendingLog() async -> ConsentLogResult? {
        var last: ConsentLogResult?
        while true {
            guard let entry = locked({ readPendingLogs().first }) else { return last }
            // The server asked for this record not to be resent yet (Retry-After).
            let notBefore = locked { logNotBefore }
            let now = clock()
            if now < notBefore { return .retryable(reason: "retry-after", retryAfterMs: notBefore - now) }
            let result = await api.logConsent(entry.request, idempotencyKey: entry.id)
            last = result
            if case let .retryable(_, retryAfterMs) = result {
                if let delay = retryAfterMs {
                    locked { logNotBefore = clock() + delay }
                    scheduleLogRetry(delay)
                }
                return result
            }
            let dequeued: Bool = locked {
                if case let .logged(_, receipt?, _) = result {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    if let data = try? encoder.encode(receipt) {
                        storage.put(keys.receipt, String(decoding: data, as: UTF8.self))
                    }
                }
                do {
                    try writePendingLogs(readPendingLogs().filter { $0.id != entry.id }, durable: storage.supportsDurableWrites)
                    return true
                } catch {
                    return false
                }
            }
            // Storage kept the head: stop rather than resend it in a loop. The next flush resends it
            // with the same idempotency key, which the server answers without logging it twice.
            if !dequeued { return last }
        }
    }

    /// Epoch ms before which the queue is not resent; set from a retryable result's Retry-After.
    private var logNotBefore: Int64 = 0
    /// Called with the delay when the server answered with Retry-After (for example
    /// `409 idempotency_in_progress`). Nil schedules a flush after the delay, so the record is
    /// resent without waiting for the next refresh; tests replace it. Never called under the lock.
    var onLogRetryAfter: ((Int64) -> Void)?

    private func scheduleLogRetry(_ delay: Int64) {
        if let hook = locked({ onLogRetryAfter }) { hook(delay); return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(delay, 0)) * 1_000_000)
            await self?.flushPendingLog()
        }
    }

    struct PendingLog: Codable, Equatable {
        let id: String
        let request: ConsentLogRequest
    }

    /// Unsent consent logs kept on the device; the oldest is dropped beyond this.
    static let maxPendingLogs = 20

    /// Bounded queue; when full the oldest unsent record is dropped so the newest decisions are kept.
    private func enqueuePendingLog(_ entry: PendingLog, durable: Bool) throws {
        try locked { try appendPendingLog(entry, durable: durable) }
    }

    /// Must be called with the lock held.
    private func appendPendingLog(_ entry: PendingLog, durable: Bool) throws {
        let queue = readPendingLogs()
        if queue.contains(where: { $0.id == entry.id }) { return }
        try writePendingLogs(Array((queue + [entry]).suffix(Self.maxPendingLogs)), durable: durable)
    }

    /// Must be called with the lock held.
    private func readPendingLogs() -> [PendingLog] {
        guard let raw = storage.get(keys.pendingLog) else { return [] }
        let data = Data(raw.utf8)
        if let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            return entries.compactMap { element in
                guard let encoded = try? JSONSerialization.data(withJSONObject: element) else { return nil }
                return try? JSONDecoder().decode(PendingLog.self, from: encoded)
            }
        }
        // An earlier release kept a single request in this slot; its id is derived from it.
        if let legacy = try? JSONDecoder().decode(ConsentLogRequest.self, from: data) {
            return [PendingLog(id: StableDigest.hex("legacy", raw), request: legacy)]
        }
        storage.remove(keys.pendingLog)
        return []
    }

    /// Must be called with the lock held.
    private func writePendingLogs(_ queue: [PendingLog], durable: Bool) throws {
        if queue.isEmpty { storage.remove(keys.pendingLog); return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let text = String(decoding: try encoder.encode(queue), as: UTF8.self)
        if durable { try storage.putDurably(keys.pendingLog, text) } else { storage.put(keys.pendingLog, text) }
    }

    // MARK: - Internals

    // Web core acceptCategory/acceptPreferences permit category state writes during TCF.
    // Preserve that API behavior, but never turn category choices into a TC action:
    // effective grants stay derived from TC data and the pending TCF audit is preserved.
    private func record(
        _ choices: [String: Bool],
        method: ConsentMethod,
        source: ConsentSource,
        config: MobileConfig
    ) async -> ConsentState {
        let state: ConsentState = locked {
            let previous = storedState()
            let newState = ConsentState(
                consentId: previous?.consentId ?? newConsentId(),
                choices: choices,
                decidedAtEpochMs: clock(),
                consentRevision: config.version.consentRevision,
                configHash: config.version.configHash,
                regionalRuleId: config.regional.ruleId,
                language: config.language.resolved,
                method: method
            )
            storage.put(keys.state, newState.toJson())
            if newState.isUserDecision && (tcfSession?.status == nil || tcfSession?.status == .dormant || tcfSession?.status == .notApplicable) {
                let request = ConsentLogRequest(
                    bannerId: config.banner.id,
                    consentChoices: choices,
                    language: config.language.resolved,
                    timestamp: Self.iso8601(newState.decidedAtEpochMs),
                    platform: options.platform.wireName,
                    sdkVersion: options.sdkVersion,
                    consentId: newState.consentId,
                    method: Self.logMethod(method, previous: previous),
                    collectionMethod: source.wireName,
                    receipt: options.requestReceipts ? true : nil,
                    receiptAudience: options.requestReceipts ? options.receiptAudience : nil
                )
                // Persist first so a crash or failure leaves it for the next refresh.
                try? appendPendingLog(PendingLog(id: UUID().uuidString, request: request), durable: false)
            }
            return newState
        }
        // Apply locally before the network round trip: listeners must not wait for the log.
        _ = try? notifyListeners()
        await flushPendingLog()
        return state
    }

    private static func logMethod(_ method: ConsentMethod, previous: ConsentState?) -> String {
        switch method {
        case .acceptAll: return "accept_all"
        case .rejectAll: return "accept_necessary"
        default: return previous?.isUserDecision == true ? "consent_changed" : "consent_given"
        }
    }

    /// Must be called with the lock held.
    private func applyHiddenRegionGrant(_ config: MobileConfig) {
        if let status = tcfSession?.status, status != .dormant && status != .notApplicable { return }
        if config.regional.showBanner { return }
        let stored = storedState()
        // A current state (a user's choice or an earlier auto-grant) is kept; only a missing,
        // outdated or expired one is replaced by the region's auto-grant.
        if let stored = stored, ConsentDecider.isCurrent(config, stored: stored, now: clock()) { return }
        let granted = Set(config.regional.defaultGrantedCategories)
        var choices: [String: Bool] = [:]
        for category in config.categories { choices[category.id] = category.required || granted.contains(category.id) }
        let state = ConsentState(
            consentId: stored?.consentId ?? newConsentId(),
            choices: choices,
            decidedAtEpochMs: clock(),
            consentRevision: config.version.consentRevision,
            configHash: config.version.configHash,
            regionalRuleId: config.regional.ruleId,
            language: config.language.resolved,
            method: .autoGrant
        )
        storage.put(keys.state, state.toJson())
    }

    private func cachedConfig() -> MobileConfig? {
        storage.get(keys.config).flatMap { try? MobileConfig.parse($0) }
    }

    private func bundledConfig() -> MobileConfig? {
        guard tcfSession?.options.enabled == true, let text = tcfSession?.options.bundledSnapshot,
              let snapshot = try? JSONDecoder().decode(GvlSnapshot.self, from: Data(text.utf8)), snapshot.usable(clock()),
              let body = snapshot.configuration, let config = try? MobileConfig.parse(body),
              config.banner.publicId == options.publicBannerId, config.environment.slug == options.environment else { return nil }
        storage.put(keys.config, body)
        return config
    }
    private func loadConfig() async throws -> MobileConfig {
        let cached = cachedConfig() ?? bundledConfig()
        let etag = cached != nil ? storage.get(keys.configEtag) : nil
        let result: ConfigFetchResult
        do {
            result = try await api.fetchConfig(
                publicBannerId: options.publicBannerId,
                environment: options.environment,
                language: options.language,
                etag: etag
            )
        } catch {
            if let cached = cached { return cached }
            throw CookieBeamConsentError.configUnavailable(reason: "No config available: \(error)")
        }
        switch result {
        case .notModified:
            guard let cached = cached else {
                throw CookieBeamConsentError.configUnavailable(reason: "Server answered 304 but no config is cached")
            }
            return cached
        case .notFound:
            storage.remove(keys.config)
            storage.remove(keys.configEtag)
            throw CookieBeamConsentError.configUnavailable(
                reason: "Banner \(options.publicBannerId) (\(options.environment)) is unknown, inactive or not published"
            )
        case let .fetched(body, newEtag):
            let config: MobileConfig
            do {
                config = try MobileConfig.parse(body)
            } catch {
                if let cached = cached { return cached }
                throw CookieBeamConsentError.configUnavailable(reason: String(describing: error))
            }
            storage.put(keys.config, body)
            if let newEtag = newEtag { storage.put(keys.configEtag, newEtag) } else { storage.remove(keys.configEtag) }
            return config
        }
    }

    private func requireConfig() throws -> MobileConfig {
        guard let config = locked({ currentConfig }) else { throw CookieBeamConsentError.notRefreshed }
        return config
    }

    @discardableResult
    private func notifyListeners() throws -> EffectiveConsent {
        let consent = try effectiveConsent()
        let callbacks = locked { listeners.map { $0.callback } }
        for callback in callbacks { callback(consent) }
        return consent
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// `2023-11-14T22:13:20Z`, with milliseconds only when non-zero (same as Java's `Instant.toString()`).
    static func iso8601(_ epochMs: Int64) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = epochMs % 1000 == 0
            ? [.withInternetDateTime]
            : [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000))
    }
}
