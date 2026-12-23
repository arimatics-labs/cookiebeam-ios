import SwiftUI
import CookieBeam

@MainActor
struct TcfLegitimateInterestView: View {
    @ObservedObject var session: TcfUiSession
    private var snapshot: TcfPresentation { session.snapshot }
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        Text(snapshot.text("liExplanation")).accessibilityIdentifier("tcf-li-explanation")
                        Text(snapshot.text("tcf.native.scopeNotice")).accessibilityIdentifier("tcf-li-scope")
                        // Row identities carry their kind: purposes and vendors share one lazy stack, and with the
                        // full list purpose 11 and vendor 11 had the same identity, which left vendor 11's rows
                        // blank (Mac run 47404880166).
                        ForEach(snapshot.purposes.filter { !$0.liVendors.isEmpty }, id: \.liRowKey) { purpose in
                            Text(purpose.text.name).font(.headline)
                            Text(purpose.text.description).accessibilityIdentifier("tcf-li-purpose-description-\(purpose.id)")
                            Toggle(snapshot.text("object"), isOn: session.binding(\.purposeLegitimateInterests, id: purpose.id, objection: true))
                                .frame(minHeight: 44).accessibilityIdentifier("tcf-object-purpose-\(purpose.id)")
                            Text(snapshot.text(session.choices.purposeLegitimateInterests.contains(purpose.id) ? "notObjected" : "objected"))
                        }
                        ForEach(snapshot.vendors.filter { !$0.liPurposes.isEmpty }, id: \.liRowKey) { vendor in
                            NavigationLink(destination: TcfVendorDetail(session: session, vendor: vendor)) { Text(vendor.name) }
                                .frame(minHeight: 44).accessibilityIdentifier("tcf-li-vendor-detail-\(vendor.id)")
                            Toggle(snapshot.text("object"), isOn: session.binding(\.vendorLegitimateInterests, id: vendor.id, objection: true))
                                .frame(minHeight: 44).accessibilityIdentifier("tcf-object-vendor-\(vendor.id)")
                            Text(snapshot.text(session.choices.vendorLegitimateInterests.contains(vendor.id) ? "notObjected" : "objected"))
                        }
                        if session.failed { Text(snapshot.text("tcf.native.notReady")).accessibilityIdentifier("tcf-error") }
                    }.padding().disabled(session.saving)
                }
                VStack(spacing: 8) {
                    Button(snapshot.text("objectAll")) { Task { await session.perform(.objectAll, screen: 2) } }.accessibilityIdentifier("tcf-object-all")
                    Button(snapshot.text("save")) { Task { await session.save() } }.accessibilityIdentifier("tcf-save")
                }.buttonStyle(TcfActionStyle()).disabled(session.saving).padding().tcfFocusSection()
            }
            .navigationTitle(snapshot.text("legitimateInterestLinkLabel"))
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(snapshot.text("back")) { session.back() }.frame(minWidth: 44, minHeight: 44).disabled(session.saving).accessibilityIdentifier("tcf-back")
            } }
        }.tcfStackNavigation()
        .tcfExitCommand { session.back() }
        .accessibilityElement(children: .contain).accessibilityIdentifier("tcf-li")
    }
}
private extension TcfPurposeRow { var liRowKey: String { "purpose-\(id)" } }
private extension TcfVendorRow { var liRowKey: String { "vendor-\(id)" } }
