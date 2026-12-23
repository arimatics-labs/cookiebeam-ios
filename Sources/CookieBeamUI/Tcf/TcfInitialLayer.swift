import SwiftUI
import CookieBeam

@MainActor
struct TcfInitialLayer: View {
    @ObservedObject var session: TcfUiSession
    private var snapshot: TcfPresentation { session.snapshot }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(snapshot.text("tcf.layer1.title")).font(.title).accessibilityAddTraits(.isHeader).accessibilityIdentifier("tcf-title")
                    Text(snapshot.counted("vendorCountText", snapshot.vendorCount)).accessibilityIdentifier("tcf-vendor-count")
                    Text(snapshot.text("storageAndDataText")).accessibilityIdentifier("tcf-storage-data")
                    Button(snapshot.text("vendorListLinkLabel")) { session.page = .vendors }
                        .frame(minHeight: 44).accessibilityIdentifier("tcf-vendors-link")
                    VStack(alignment: .leading, spacing: 12) {
                        standardGroup([.stack, .purpose], heading: "purposesHeading")
                        standardGroup([.specialFeature], heading: "specialFeaturesHeading")
                        standardGroup([.specialPurpose], heading: "specialPurposesNotice")
                    }.accessibilityElement(children: .contain).accessibilityIdentifier("tcf-initial-standard-texts")
                    Text(snapshot.text("tcf.native.scopeNotice")).accessibilityIdentifier("tcf-scope")
                    Text(snapshot.text("tcf.native.withdrawalLocation").replacingOccurrences(of: "{location}", with: snapshot.privacyChoicesLocation))
                        .accessibilityIdentifier("tcf-withdrawal")
                    Text(snapshot.text("legitimateInterestNotice")).accessibilityIdentifier("tcf-li-notice")
                    Button(snapshot.text("legitimateInterestLinkLabel")) { session.page = .legitimateInterest }
                        .frame(minHeight: 44).accessibilityIdentifier("tcf-li-link")
                    TcfSafeLink(title: snapshot.text("privacyPolicy"), url: snapshot.privacyURL)
                    if session.failed { Text(snapshot.text("tcf.native.notReady")).accessibilityIdentifier("tcf-error") }
                }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            VStack(spacing: 8) {
                Button(snapshot.text("acceptAll")) { Task { await session.perform(.acceptAll, screen: 1) } }.accessibilityIdentifier("tcf-accept")
                Button(snapshot.text("rejectAllLabel")) { Task { await session.perform(.rejectAll, screen: 1) } }.accessibilityIdentifier("tcf-reject")
                Button(snapshot.text("tcf.native.manageOptions")) { session.page = .secondary }.accessibilityIdentifier("tcf-manage")
            }.buttonStyle(TcfActionStyle()).padding().disabled(session.saving).tcfFocusSection()
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("tcf-initial")
        .interactiveDismissDisabled()
        .tcfExitCommand {} // Menu is never a choice: the first layer stays until an action.
    }
    @ViewBuilder private func standardGroup(_ kinds: [TcfInitialText.Kind], heading: String) -> some View {
        let rows = snapshot.initialTexts.filter { kinds.contains($0.kind) }
        if !rows.isEmpty {
            Text(snapshot.text(heading)).accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.text.name).font(.headline).accessibilityIdentifier("tcf-standard-" + row.id + "-name")
                    Text(row.text.description)
                }
            }
        }
    }
}

struct TcfSafeLink: View {
    let title: String
    let url: URL?
    var body: some View {
        if let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil {
            Link(title, destination: url).frame(minHeight: 44)
        }
    }
}

@MainActor
private struct TcfConsentModifier: ViewModifier {
    @ObservedObject var model: TcfConsentModel
    func body(content: Content) -> some View {
        content
            .cookieBeamConsentSheet(isPresented: $model.categoryPresented, model: model.categoryModel)
            .tcfFullScreenCover(isPresented: $model.tcfPresented, onDismiss: model.didDismissTcfPresentation) {
                if let session = model.session {
                    TcfNativePresentation(session: session).interactiveDismissDisabled().tcfDebugOnScreen(model)
                }
            }
            .alert(model.withdrawalText("title"), isPresented: $model.withdrawalPresented) {
                // Withdrawal and Close only: this dialog has no way to grant consent.
                Button(model.withdrawalText("withdrawAll"), role: .destructive) { Task { await model.confirmWithdrawal() } }
                    .accessibilityIdentifier("tcf-withdrawal-only-withdraw")
                Button(model.withdrawalText("close"), role: .cancel) {}
                    .accessibilityIdentifier("tcf-withdrawal-only-close")
            } message: {
                Text(model.withdrawalMessage)
            }
            .onChange(of: model.withdrawalPresented) { presented in if !presented { model.didDismissTcfPresentation() } }
            .onChange(of: model.status) { _ in model.showBannerIfNeeded() }
            .onAppear { model.showBannerIfNeeded() }
    }
}
public extension View {
    /// Presents the SDK-owned TCF layers, or the category sheet when TCF is dormant.
    @MainActor func cookieBeamConsent(model: TcfConsentModel) -> some View { modifier(TcfConsentModifier(model: model)) }
}

@MainActor
struct TcfNativePresentation: View {
    @ObservedObject var session: TcfUiSession
    var body: some View {
        Group {
            switch session.page {
            case .initial: TcfInitialLayer(session: session)
            case .secondary, .vendors: TcfSecondaryLayer(session: session)
            case .legitimateInterest: TcfLegitimateInterestView(session: session)
            }
        }
            .overlay(alignment: .topTrailing) {
                #if DEBUG
                if ProcessInfo.processInfo.environment["COOKIEBEAM_TCF_VALIDATION"] == "1" {
                    // Read-only provenance for real sample screenshots; never a CMP override.
                    Text(String(UserDefaults.standard.integer(forKey: "IABTCF_CmpSdkID")))
                        .font(.caption).accessibilityIdentifier("tcf-validation-identity")
                }
                #endif
            }
    }
}

private extension View {
    @ViewBuilder func tcfFullScreenCover<Content: View>(isPresented: Binding<Bool>, onDismiss: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) -> some View {
        #if os(iOS) || os(tvOS)
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #else
        // macOS is a package-compilation/test host, not a supported consent platform.
        sheet(isPresented: isPresented, onDismiss: onDismiss, content: content)
        #endif
    }
}
