#if canImport(JavaScriptCore)
import XCTest
import Combine
@testable import CookieBeam
@testable import CookieBeamUI
@MainActor
final class TcfSnapshotPresentationTests: XCTestCase {
    func testBufferedOldStatusesDoNotDismissTheCurrentPresentation() async throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        let snapshot = TcfActionRoutingTests.snapshot()
        model.presentationSnapshot = { snapshot }
        sdk.applyTcfState(.notReady, data: nil)
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertTrue(model.showBannerIfNeeded())
        let session = try XCTUnwrap(model.session)
        // Prove the observation task consumed a buffered notification before checking the session.
        let reconciled = expectation(description: "Buffered status was observed")
        let subscription = model.$status.dropFirst().first().sink { _ in reconciled.fulfill() }
        defer { subscription.cancel() }
        await fulfillment(of: [reconciled], timeout: 5)
        XCTAssertEqual(model.status, .awaitingAction)
        XCTAssertTrue(model.tcfPresented)
        XCTAssertTrue(model.session === session)
        XCTAssertNil(model.lastError)
    }
    /// Stale GVL, offline, consent stored: Privacy choices opens the withdrawal-only dialog (no layer,
    /// no grant). Before this, presentPrivacyChoices returned false and the user could not withdraw.
    func testPrivacyChoicesOffersWithdrawalOnlyWhenTheLayerCannotBeShown() async throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        model.presentationSnapshot = { nil }
        var available = false; var withdrawals = 0
        model.withdrawalOnlyAvailable = { available }
        model.withdrawAll = { withdrawals += 1 }
        sdk.applyTcfState(.notReady, data: nil)
        XCTAssertFalse(model.presentPrivacyChoices()); XCTAssertEqual(model.lastError, .notReady)
        XCTAssertFalse(model.withdrawalPresented)
        available = true
        XCTAssertTrue(model.presentPrivacyChoices())
        XCTAssertTrue(model.withdrawalPresented); XCTAssertFalse(model.tcfPresented); XCTAssertNil(model.session)
        XCTAssertNil(model.lastError)
        XCTAssertEqual(model.withdrawalText("withdrawAll"), "Reject all")
        model.withdrawalPresented = false // SwiftUI closes the alert on the tap, before the save
        await model.confirmWithdrawal()
        XCTAssertEqual(withdrawals, 1); XCTAssertNil(model.lastError)
        XCTAssertFalse(model.withdrawalPresented); XCTAssertFalse(model.withdrawalFailed)
        model.withdrawAll = { throw TcfLifecycle.Failure.notReady }
        await model.confirmWithdrawal()
        XCTAssertEqual(model.lastError, .saveFailed)
        // A failed save reopens the dialog with the error, so it never passes for a withdrawal.
        XCTAssertTrue(model.withdrawalPresented); XCTAssertTrue(model.withdrawalFailed)
        XCTAssertTrue(model.withdrawalMessage.hasPrefix(model.withdrawalText("tcf.native.notReady")))
        XCTAssertTrue(model.presentPrivacyChoices()); XCTAssertFalse(model.withdrawalFailed)
        // Current with a showable layer still opens the full secondary layer.
        model.presentationSnapshot = { TcfActionRoutingTests.snapshot() }
        sdk.applyTcfState(.current, data: nil)
        XCTAssertTrue(model.presentPrivacyChoices()); XCTAssertTrue(model.tcfPresented)
    }
    func testHostFocusRequestWaitsForModalDismissal() throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        model.presentationSnapshot = { TcfActionRoutingTests.snapshot() }
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertTrue(model.showBannerIfNeeded())
        let revision = model.hostFocusRevision
        model.didDismissTcfPresentation()
        XCTAssertEqual(model.hostFocusRevision, revision, "An active layer keeps focus")
        try XCTUnwrap(model.session).finish()
        XCTAssertEqual(model.hostFocusRevision, revision, "The binding changes before the dismissal animation ends")
        model.didDismissTcfPresentation()
        XCTAssertEqual(model.hostFocusRevision, revision + 1)
        XCTAssertNil(model.session)
        XCTAssertNil(sdk.tcData, "A focus handoff must not record consent")
        model.didDismissTcfPresentation()
        XCTAssertEqual(model.hostFocusRevision, revision + 1)
    }
    /// A bridge installs its host just in time: the host's onAppear opens the first layer, then the
    /// explicit Privacy choices request arrives. The request must win while that layer is untouched.
    func testPrivacyChoicesReplacesAnUntouchedAutomaticFirstLayer() throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        model.presentationSnapshot = { TcfActionRoutingTests.snapshot() }
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertTrue(model.showBannerIfNeeded())
        XCTAssertEqual(model.session?.page, .initial)
        XCTAssertTrue(model.presentPrivacyChoices())
        let reopened = try XCTUnwrap(model.session)
        XCTAssertTrue(reopened.reopened); XCTAssertEqual(reopened.page, .secondary); XCTAssertTrue(model.tcfPresented)
        // A reopened layer, or a first layer the user has moved on from, is never replaced.
        XCTAssertTrue(model.presentPrivacyChoices()); XCTAssertTrue(model.session === reopened)
        reopened.finish()
        XCTAssertTrue(model.showBannerIfNeeded())
        let first = try XCTUnwrap(model.session); first.page = .secondary
        XCTAssertTrue(model.presentPrivacyChoices()); XCTAssertTrue(model.session === first)
        XCTAssertNil(sdk.tcData, "Replacing a layer must not record consent")
    }
    func testLeavingActiveTcfClosesTheOldPresentation() throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        model.presentationSnapshot = { TcfActionRoutingTests.snapshot() }
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertTrue(model.showBannerIfNeeded()); XCTAssertTrue(model.tcfPresented)
        sdk.applyTcfState(.notReady, data: nil)
        XCTAssertFalse(model.showBannerIfNeeded()); XCTAssertFalse(model.tcfPresented)
        XCTAssertNil(model.session); XCTAssertFalse(model.categoryPresented)
    }
    /// Hosted run 41743412627: the evidence reset and the pre-GVL refresh step published `.dormant`
    /// and `.notReady` before `.awaitingAction`. Those buffered stream values reached the model after
    /// the first layer had opened from the live state, closed it, and nothing reopened it.
    func testBufferedStaleStatusNeverClosesTheOpenFirstLayer() async throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        model.presentationSnapshot = { TcfActionRoutingTests.snapshot() }
        sdk.applyTcfState(.dormant, data: nil)
        sdk.applyTcfState(.notReady, data: nil)
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertTrue(model.showBannerIfNeeded()); XCTAssertTrue(model.tcfPresented)
        let opened = try XCTUnwrap(model.session)
        for _ in 0..<20 { await Task.yield() } // let the observation tasks drain the buffered values
        XCTAssertTrue(model.tcfPresented, "A stale buffered status must not dismiss the layer")
        XCTAssertTrue(model.session === opened); XCTAssertNil(model.lastError); XCTAssertEqual(model.status, .awaitingAction)
        // A real transition still closes it.
        sdk.applyTcfState(.notReady, data: nil)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(model.tcfPresented); XCTAssertNil(model.session); XCTAssertEqual(model.lastError, .notReady)
    }
    /// A new revision while the layer is open and untouched (e.g. the GVL refresh after a cached-GVL
    /// launch) rebuilds the layer from the new snapshot; without a snapshot it closes and reports.
    func testNewRevisionRebuildsTheOpenLayerFromTheNewSnapshot() async throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false))
        let model = try TcfConsentModel(consent: sdk)
        var revision: String? = "r1"
        model.presentationSnapshot = {
            revision.map { .init(revision: $0, displayLanguage: "en", vendorCount: 4, lifetimeDays: 365, privacyChoicesLocation: "Settings") }
        }
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertTrue(model.showBannerIfNeeded())
        for _ in 0..<20 { await Task.yield() }
        // The new revision arrives through the status stream, with no status change, so no
        // `onChange(of: status)` and no host call would ever reopen a closed layer.
        revision = "r2"
        sdk.applyTcfState(.awaitingAction, data: nil)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(model.tcfPresented, "A new revision must rebuild the open layer, not close it"); XCTAssertNil(model.lastError)
        XCTAssertEqual(model.session?.snapshot.revision, "r2"); XCTAssertEqual(model.session?.reopened, false)
        revision = nil
        sdk.applyTcfState(.awaitingAction, data: nil)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertFalse(model.tcfPresented); XCTAssertNil(model.session); XCTAssertEqual(model.lastError, .presentationUnavailable)
    }
    func testUnavailableOrMissingSnapshotNeverFallsBackToCategories() throws {
        let sdk = try CookieBeamConsent(options: .init(publicBannerId: "fixture"), storage: InMemoryConsentStorage(),
            api: TcDataApiTests.Api(), tcf: .init(enabled: false, bundledSnapshot: "not a snapshot"))
        let model = try TcfConsentModel(consent: sdk)
        sdk.applyTcfState(.notReady, data: nil)
        XCTAssertFalse(model.showBannerIfNeeded())
        XCTAssertFalse(model.categoryPresented); XCTAssertFalse(model.tcfPresented)
        XCTAssertEqual(model.lastError, .notReady)
        sdk.applyTcfState(.awaitingAction, data: nil)
        XCTAssertFalse(model.showBannerIfNeeded())
        XCTAssertFalse(model.categoryPresented); XCTAssertFalse(model.tcfPresented)
        XCTAssertEqual(model.lastError, .presentationUnavailable)
        XCTAssertFalse(model.presentPrivacyChoices())
    }
}
#endif
