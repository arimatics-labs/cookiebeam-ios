import SwiftUI
import CookieBeam

@MainActor
struct TcfSecondaryLayer: View {
    @ObservedObject var session: TcfUiSession
    private var snapshot: TcfPresentation { session.snapshot }
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollView {
                    // Not lazy: the page has a bounded number of rows (the vendor list below keeps its
                    // own lazy stack), and on iPad the app froze on a scroll right after XCUITest
                    // hit-tested a row the lazy stack had built off screen (hosted runs 47207916388,
                    // 47215409944; cause not proven, no call stacks were captured).
                    VStack(alignment: .leading, spacing: 20) {
                        if session.page == .vendors {
                            TcfVendorList(session: session, ids: snapshot.vendors.map(\.id))
                                .accessibilityIdentifier("tcf-vendors")
                        } else {
                            // TCF Policies App. B C(c)(VI): consequences of consenting, not consenting and
                            // withdrawing, before the purpose switches. Served translated by the server.
                            Text(snapshot.text("layer2ConsequencesNotice")).accessibilityIdentifier("tcf-consequences-notice")
                            purposeSection
                            standardSection("specialFeatures", items: snapshot.specialFeatures, optIn: true)
                            // TCF Policies App. B B(f) (TCF 2.4, Google CMP Policy Check 14): vendor choices
                            // cover purposes and special features only, no objection to special purposes,
                            // special features may serve Special Purpose 1. Served translated by the server.
                            Text(snapshot.text("layer2SpecialPurposesNotice"))
                            standardSection("specialPurposes", items: snapshot.specialPurposes)
                            // TCF Policies App. B B(f) (5.0.b): the IAB standard Features text comes first and
                            // feature rows carry no control (same order as the web layer, tcf-special-features.ts).
                            standardSection("features", items: snapshot.features, intro: snapshot.featuresStandardText)
                            Button(snapshot.text("vendorListLinkLabel")) { session.page = .vendors }
                                .frame(minHeight: 44).accessibilityIdentifier("tcf-vendors-link")
                            Text(snapshot.text("legitimateInterestNotice"))
                            Button(snapshot.text("legitimateInterestLinkLabel")) { session.page = .legitimateInterest }
                                .frame(minHeight: 44).accessibilityIdentifier("tcf-li-link")
                            // Own storage before the provider lists: a banner that follows Google's
                            // list has hundreds of providers, and the disclosure must not sit below them.
                            storageDisclosure
                            otherVendors
                        }
                        if session.failed { Text(snapshot.text("tcf.native.notReady")).accessibilityIdentifier("tcf-error") }
                    }.padding().frame(maxWidth: .infinity, alignment: .leading)
                }
                actionBar.tcfFocusSection()
            }
            .navigationTitle(snapshot.text("title"))
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(snapshot.text(session.reopened && session.page == .secondary ? "close" : "back")) { session.back() }
                    .frame(minWidth: 44, minHeight: 44).disabled(session.saving)
                    .accessibilityIdentifier(session.reopened && session.page == .secondary ? "tcf-close" : "tcf-back")
            } }
        }
        .tcfStackNavigation()
        .tcfExitCommand { session.back() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("tcf-secondary")
    }
    private var purposeSection: some View {
        Group {
            Text(snapshot.text("purposes")).font(.title2).accessibilityAddTraits(.isHeader)
            ForEach(snapshot.purposes) { purpose in
                VStack(alignment: .leading, spacing: 8) {
                    Text(purpose.text.name).font(.headline).accessibilityIdentifier("tcf-purpose-name-\(purpose.id)")
                    NavigationLink(destination: TcfTextDetail(text: purpose.text, examplesLabel: snapshot.text("examplesLabel"))) {
                        Text(purpose.text.description).fixedSize(horizontal: false, vertical: true)
                    }.frame(minHeight: 44).accessibilityIdentifier("tcf-purpose-detail-\(purpose.id)")
                    if !purpose.consentVendors.isEmpty {
                        Toggle(snapshot.text("consent"), isOn: session.binding(\.purposeConsents, id: purpose.id))
                            .frame(minHeight: 44).accessibilityIdentifier("tcf-consent-purpose-\(purpose.id)")
                    }
                    vendorCount(purpose.consentVendors, key: "consentCount", id: "tcf-consent-count-\(purpose.id)")
                    vendorCount(purpose.liVendors, key: "liCount", id: "tcf-li-count-\(purpose.id)")
                }.disabled(session.saving)
            }
        }
    }
    private func vendorCount(_ ids: [Int], key: String, id: String) -> some View {
        NavigationLink(destination: ScrollView { TcfVendorList(session: session, ids: ids).padding().accessibilityIdentifier("tcf-filtered-vendors") }) {
            Text(snapshot.counted(key, ids.count)).fixedSize(horizontal: false, vertical: true)
        }.frame(minHeight: 44).accessibilityIdentifier(id)
    }
    private func standardSection(_ title: String, items: [TcfStandardText], optIn: Bool = false, intro: String? = nil) -> some View {
        Group {
            if !items.isEmpty {
                Text(snapshot.text(title)).font(.title2).accessibilityAddTraits(.isHeader)
                if let intro {
                    Text(intro).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("tcf-\(title)-standard-text")
                }
                ForEach(items) { item in
                    NavigationLink(destination: TcfTextDetail(text: item, examplesLabel: snapshot.text("examplesLabel"))) {
                        Text(item.name).fixedSize(horizontal: false, vertical: true)
                    }.frame(minHeight: 44)
                    if optIn {
                        Toggle(item.name, isOn: session.binding(\.specialFeatureOptins, id: item.id))
                            .frame(minHeight: 44).disabled(session.saving).accessibilityIdentifier("tcf-special-feature-\(item.id)")
                    }
                }
            }
        }
    }
    private var otherVendors: some View {
        Group {
            if !snapshot.nonTcfVendors.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(snapshot.text("nonTcfVendors")).font(.title2).accessibilityAddTraits(.isHeader)
                    ForEach(snapshot.nonTcfVendors) { vendor in
                        Text(vendor.name).font(.headline); Text(vendor.description)
                        TcfSafeLink(title: snapshot.text("privacyPolicy"), url: vendor.policyURL)
                    }
                }.accessibilityElement(children: .contain).accessibilityIdentifier("tcf-other-vendors")
            }
            if !snapshot.additionalProviders.isEmpty {
                Text(snapshot.text("additionalProviders")).font(.title2).accessibilityAddTraits(.isHeader)
                // Lazy like the vendor list: a banner that follows Google's list has hundreds of providers.
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(snapshot.additionalProviders) { provider in
                        Toggle(provider.name, isOn: session.providerBinding(provider.id))
                            .frame(minHeight: 44).disabled(session.saving).accessibilityIdentifier("tcf-atp-\(provider.id)")
                        Text(provider.description)
                        TcfSafeLink(title: snapshot.text("privacyPolicy"), url: provider.policyURL)
                    }
                }
            }
        }
    }
    private var storageDisclosure: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(snapshot.text("storageDisclosureHeader")).font(.title2).accessibilityAddTraits(.isHeader)
            Text(snapshot.storageDisclosure).tcfSelectableText().accessibilityIdentifier("tcf-storage-disclosure")
        }
    }
    private var actionBar: some View {
        VStack(spacing: 8) {
            Button(snapshot.text("save")) { Task { await session.save() } }.accessibilityIdentifier("tcf-save")
            Button(snapshot.text("acceptAll")) { Task { await session.perform(.acceptAll, screen: 2) } }.accessibilityIdentifier("tcf-accept")
            Button(snapshot.text("rejectAllLabel")) { Task { await session.perform(.rejectAll, screen: 2) } }.accessibilityIdentifier("tcf-reject")
            if session.reopened {
                Button(snapshot.text("withdrawAll")) { Task { await session.perform(.withdrawAll, screen: 2) } }.accessibilityIdentifier("tcf-withdraw")
            }
        }.buttonStyle(TcfActionStyle()).disabled(session.saving).padding()
    }
}

struct TcfTextDetail: View {
    let text: TcfStandardText
    let examplesLabel: String
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(text.name).font(.title2).accessibilityAddTraits(.isHeader)
                Text(text.description)
                if !text.illustrations.isEmpty {
                    Text(examplesLabel).font(.headline)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(text.illustrations.enumerated()), id: \.offset) { _, value in Text(value) }
                    }.accessibilityElement(children: .contain).accessibilityIdentifier("tcf-examples-\(text.id)")
                }
            }.fixedSize(horizontal: false, vertical: true).padding()
        }
    }
}

@MainActor
struct TcfVendorList: View {
    @ObservedObject var session: TcfUiSession
    let ids: [Int]
    var body: some View {
        let allowed = Set(ids)
        LazyVStack(alignment: .leading, spacing: 12) {
            ForEach(session.snapshot.vendors.filter { allowed.contains($0.id) }) { vendor in
                NavigationLink(destination: TcfVendorDetail(session: session, vendor: vendor)) { Text(vendor.name) }
                    .frame(minHeight: 44).accessibilityIdentifier("tcf-vendor-detail-\(vendor.id)")
                if !vendor.consentPurposes.isEmpty {
                    Toggle(vendor.name, isOn: session.binding(\.vendorConsents, id: vendor.id))
                        .frame(minHeight: 44).disabled(session.saving).accessibilityIdentifier("tcf-consent-vendor-\(vendor.id)")
                }
            }
        }
    }
}

@MainActor
struct TcfVendorDetail: View {
    @ObservedObject var session: TcfUiSession
    let vendor: TcfVendorRow
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(vendor.name).font(.title).accessibilityAddTraits(.isHeader)
                ForEach(vendor.details) { detail in
                    VStack(alignment: .leading, spacing: 4) { Text(detail.label).font(.headline); Text(detail.value) }
                        .accessibilityElement(children: .combine).accessibilityIdentifier("tcf-vendor-\(vendor.id)-\(detail.id)")
                }
                TcfSafeLink(title: session.snapshot.text("privacyPolicy"), url: vendor.privacyURL).accessibilityIdentifier("tcf-vendor-privacy-\(vendor.id)")
                TcfSafeLink(title: session.snapshot.text("liClaim"), url: vendor.legitimateInterestURL).accessibilityIdentifier("tcf-vendor-li-\(vendor.id)")
                TcfSafeLink(title: session.snapshot.text("storage"), url: vendor.storageURL)
                if !vendor.consentPurposes.isEmpty {
                    Toggle(session.snapshot.text("consent"), isOn: session.binding(\.vendorConsents, id: vendor.id))
                        .frame(minHeight: 44).accessibilityIdentifier("tcf-consent-vendor-\(vendor.id)")
                }
                ForEach(session.snapshot.purposes.filter { vendor.consentPurposes.contains($0.id) }) { purpose in
                    Toggle(purpose.text.name, isOn: session.binding(\.purposeConsents, id: purpose.id)).frame(minHeight: 44)
                }
                if !vendor.liPurposes.isEmpty {
                    Toggle(session.snapshot.text("object"), isOn: session.binding(\.vendorLegitimateInterests, id: vendor.id, objection: true))
                        .frame(minHeight: 44).accessibilityIdentifier("tcf-object-vendor-\(vendor.id)")
                }
            }.fixedSize(horizontal: false, vertical: true).padding().disabled(session.saving)
        }
    }
}

extension View {
    @ViewBuilder func tcfStackNavigation() -> some View {
        #if os(iOS) || os(tvOS)
        navigationViewStyle(.stack)
        #else
        self
        #endif
    }
    /// Text selection does not exist on tvOS; the keys stay readable.
    @ViewBuilder func tcfSelectableText() -> some View {
        #if os(tvOS)
        self
        #else
        textSelection(.enabled)
        #endif
    }
    /// tvOS Menu: the same as the Back/Close control, never a consent action.
    @ViewBuilder func tcfExitCommand(_ action: @escaping () -> Void) -> some View {
        #if os(tvOS)
        onExitCommand(perform: action)
        #else
        self
        #endif
    }
    /// tvOS: a D-pad move out of scrolling content lands in this group (focus engine section).
    @ViewBuilder func tcfFocusSection() -> some View {
        #if os(tvOS)
        focusSection()
        #else
        self
        #endif
    }
}
