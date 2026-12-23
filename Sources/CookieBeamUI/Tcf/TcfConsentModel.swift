import Foundation
import SwiftUI
import CookieBeam

/// Own one instance with the SDK instance, before its first refresh. All public TCF
/// information is read-only; only the SDK's native views can commit a TCF action.
@MainActor
public final class TcfConsentModel: ObservableObject {
    public enum PresentationError: Error, Equatable { case notReady, presentationUnavailable, saveFailed }
    public let consent: CookieBeamConsent
    public let categoryModel: ConsentSheetModel
    @Published public private(set) var status: TcfStatus
    @Published public private(set) var data: TcData?
    @Published public private(set) var lastError: PresentationError?
    @Published var categoryPresented = false
    @Published var tcfPresented = false
    /// Withdrawal-only dialog: stored consent exists but the layers cannot be shown (cached GVL over
    /// 7 days old or missing, device offline). It offers withdrawal and Close, never a grant.
    @Published var withdrawalPresented = false
    /// The last withdrawal from that dialog failed: it is shown again with the error, like Android's
    /// dialog, so a failed save never looks like a completed withdrawal.
    @Published private(set) var withdrawalFailed = false
    // Internal seams, like `presentationSnapshot`; default to the Foundation bridge.
    lazy var withdrawalOnlyAvailable: () -> Bool = { [unowned self] in self.consent.tcfWithdrawalOnlyAvailable }
    lazy var withdrawAll: () async throws -> Void = { [unowned self] in try await self.consent.withdrawTcfConsent() }
    @Published private(set) var hostFocusRevision: UInt = 0
    private var focusRestoration = TcfFocusRestoration()
    // Deliberately internal, so hosts cannot provide their own vendor/consent model.
    // Defaults to the Foundation snapshot adapter; tests may substitute a fixture.
    var presentationSnapshot: (() -> TcfPresentation?)?
    private var cachedPresentation: TcfPresentation?
    @Published private(set) var session: TcfUiSession?
    private var observation: Task<Void, Never>?
    private var dataObservation: Task<Void, Never>?
    #if DEBUG
    /// TCF layer views currently on screen (appeared minus disappeared, so an old layer's late
    /// `onDisappear` cannot hide a new one); read only by `TcfDebugDriver`.
    var debugLayersOnScreen = 0
    #endif

    public convenience init(consent: CookieBeamConsent) throws {
        #if os(tvOS)
        let tv = true
        #else
        let tv = false
        #endif
        try self.init(consent: consent, persistence: UserDefaultsInAppKeyStore(
            publicBannerId: consent.options.publicBannerId, environment: consent.options.environment, tv: tv))
    }

    /// Test seam: unsigned simulator test bundles have no Keychain entitlement, so the real journal
    /// reads `.unreadable` there. Platform tests pass an in-memory journal; apps use the public init.
    init(consent: CookieBeamConsent, persistence: TcfPersistence) throws {
        self.consent = consent
        categoryModel = ConsentSheetModel(consent: consent)
        status = consent.tcfStatus; data = consent.tcData
        let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        #if os(tvOS)
        let tv = true
        #else
        let tv = false
        #endif
        try consent.installTcfPlatform(persistence: persistence,
            cacheDirectory: caches.appendingPathComponent("CookieBeam/TCF", isDirectory: true), tv: tv)
        presentationSnapshot = { [weak self] in self?.foundationPresentation(tv: tv) }
        status = consent.tcfStatus; data = consent.tcData
        // The streams only signal that something changed. Their buffered values reach this main-actor
        // task later than `showBannerIfNeeded()` reads the live state, so applying a buffered value
        // could replay a stale `.dormant`/`.notReady` (from the evidence reset or the pre-GVL refresh
        // step) after the first layer opened. That closed the layer, and `onChange(of: status)` never
        // fired to reopen it because the rendered status was unchanged (hosted run 41743412627: no
        // first layer, with and without presentation-unavailable). Always apply the live state.
        let statuses = consent.tcfStatusUpdates
        observation = Task { [weak self] in
            for await _ in statuses {
                guard !Task.isCancelled, let self else { return }
                self.receiveStatus(self.consent.tcfStatus)
            }
        }
        let dataChanges = consent.tcDataUpdates
        dataObservation = Task { [weak self] in
            for await _ in dataChanges {
                guard !Task.isCancelled, let self else { return }
                self.data = self.consent.tcData
            }
        }
        #if DEBUG
        TcfDebugDriver.register(self)
        #endif
    }
    deinit { observation?.cancel(); dataObservation?.cancel() }

    /// One rendering model per Foundation revision; a new revision rebuilds it from the
    /// same detached snapshot the commit is checked against.
    private func foundationPresentation(tv: Bool) -> TcfPresentation? {
        guard let snapshot = consent.tcfPresentationSnapshot() else { cachedPresentation = nil; return nil }
        if let cached = cachedPresentation, cached.revision == snapshot.revision { return cached }
        let policy = consent.config?.links.privacyPolicyUrl.flatMap(URL.init(string:))
        // Hosts pass their actual settings route in TcfOptions; without one the presentation
        // uses the served `tcf.native.privacyChoicesLocation` (Android does the same).
        cachedPresentation = try? TcfPresentation(snapshot: snapshot, privacyChoicesLocation: consent.tcfPrivacyChoicesLocation,
                                                  privacyPolicyURL: policy, tv: tv)
        return cachedPresentation
    }

    /// Call after refresh, or use the automatic presentation hook. An unavailable
    /// TCF presentation never falls through to category consent.
    @discardableResult public func showBannerIfNeeded() -> Bool {
        receiveStatus(consent.tcfStatus); data = consent.tcData
        switch status {
        case .dormant, .notApplicable:
            categoryModel.reload()
            categoryPresented = (try? consent.effectiveConsent().decision.needsBanner) == true
            return categoryPresented
        case .current: return false
        case .notReady: lastError = .notReady; return false
        case .awaitingAction: return openTcf(reopened: false)
        }
    }
    @discardableResult public func presentPrivacyChoices() -> Bool {
        receiveStatus(consent.tcfStatus)
        if status == .dormant || status == .notApplicable {
            categoryModel.reload(); categoryPresented = true; return true
        }
        if (status == .current || status == .awaitingAction), presentationSnapshot?() != nil { return openTcf(reopened: true) }
        // The user can always withdraw, even with a stale GVL and no network.
        if withdrawalOnlyAvailable() {
            receiveStatus(consent.tcfStatus); data = consent.tcData
            lastError = nil; withdrawalFailed = false; focusRestoration.presented(); withdrawalPresented = true; return true
        }
        guard status == .current || status == .awaitingAction else { lastError = .notReady; return false }
        return openTcf(reopened: true)
    }
    func withdrawalText(_ key: String) -> String { TcfCopy.text(key, copy: consent.tcfCopy) }
    /// Withdraws all TCF consent from the withdrawal-only dialog. Never grants.
    func confirmWithdrawal() async {
        var failed = false
        do { try await withdrawAll() } catch { failed = true }
        // A stale-GVL withdrawal leaves the status not-ready by design; that is not an error here.
        receiveStatus(consent.tcfStatus); data = consent.tcData
        lastError = failed ? .saveFailed : nil
        withdrawalFailed = failed
        // SwiftUI closes an alert as soon as a button is tapped, before the save finishes. Reopen it
        // on failure so the user sees the error and can retry or close.
        if failed { focusRestoration.presented(); withdrawalPresented = true }
    }
    var withdrawalMessage: String {
        let notice = withdrawalText("tcf.native.withdrawalOnly")
        return withdrawalFailed ? withdrawalText("tcf.native.notReady") + "\n\n" + notice : notice
    }
    private func receiveStatus(_ value: TcfStatus) {
        status = value
        if value == .notReady || value == .dormant || value == .notApplicable {
            tcfPresented = false; session = nil
        }
        if value == .notReady { lastError = .notReady }
        if value != .dormant && value != .notApplicable { categoryPresented = false }
        // The session's own commit changes the revision; it closes itself via `finish`.
        // Any other new revision (for example the GVL refresh that follows a cached-GVL launch)
        // rebuilds the open layer from the new snapshot in the same update, so nothing is ever
        // committed against stale content and the layer never disappears without a choice.
        // Without a usable new snapshot the layer closes and reports presentationUnavailable.
        if let current = session, !current.saving, presentationSnapshot?()?.revision != current.snapshot.revision {
            tcfPresented = false; session = nil
            if value == .awaitingAction || value == .current { _ = openTcf(reopened: current.reopened) }
            else { lastError = .presentationUnavailable }
        }
    }
    func didDismissTcfPresentation() {
        guard focusRestoration.dismissed(hasActivePresentation: tcfPresented || categoryPresented || withdrawalPresented) else { return }
        hostFocusRevision &+= 1
    }
    private func openTcf(reopened: Bool) -> Bool {
        guard let snapshot = presentationSnapshot?() else {
            lastError = .presentationUnavailable; return false
        }
        if tcfPresented {
            // An explicit reopen wins over a first layer that opened automatically and is still
            // untouched (a bridge installs its host just in time, and the host's onAppear opens the
            // first layer before the reopen arrives). Anything further along is left alone.
            guard reopened, let current = session, !current.reopened, !current.saving, current.page == .initial else { return true }
        }
        session = TcfUiSession(snapshot: snapshot, reopened: reopened,
            isCurrent: { [weak self] in
                guard let self, self.consent.tcfStatus == .awaitingAction || self.consent.tcfStatus == .current else { return false }
                return self.presentationSnapshot?()?.revision == snapshot.revision
            }, commit: { [weak self] action, screen in
                guard let self else { throw PresentationError.notReady }
                try await self.consent.commitTcfAction(action, screen: screen, expectedRevision: snapshot.revision)
            }, finish: { [weak self] in
                self?.tcfPresented = false; self?.session = nil
            })
        lastError = nil; focusRestoration.presented(); tcfPresented = true; return true
    }
}
