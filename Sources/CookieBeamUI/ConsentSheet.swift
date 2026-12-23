import SwiftUI
import CookieBeam

/// State behind ``ConsentSheet``: the config's categories, the toggle positions and the save actions.
@MainActor
public final class ConsentSheetModel: ObservableObject {
    public let consent: CookieBeamConsent
    @Published public private(set) var config: MobileConfig?
    /// Toggle position per category id.
    @Published public var choices: [String: Bool] = [:]
    @Published public private(set) var isSaving = false
    /// The last save error, for display; nil after a successful save.
    @Published public private(set) var lastError: String?

    public init(consent: CookieBeamConsent) {
        self.consent = consent
        reload()
    }

    /// Re-reads the config and the stored decision (call after ``CookieBeamConsent/refresh()``).
    public func reload() {
        config = consent.config
        if let config = config {
            choices = Self.initialChoices(config, stored: consent.storedState())
        }
    }

    /// Required and region-unscoped categories on; otherwise the stored user decision, else the
    /// category's `defaultEnabled` (which the server already sets to false in opt-in regions).
    /// Same rules as ``ConsentUi/preferences(_:stored:)`` (and the Android UI).
    public nonisolated static func initialChoices(_ config: MobileConfig, stored: ConsentState?) -> [String: Bool] {
        ConsentUi.preferences(config, stored: stored).choices()
    }

    /// Categories shown on but not changeable: required ones and those the region does not put
    /// under consent.
    public nonisolated static func lockedCategories(_ config: MobileConfig) -> Set<String> {
        Set(ConsentUi.preferences(config, stored: nil).categories.filter(\.locked).map(\.id))
    }

    public func binding(for categoryId: String) -> Binding<Bool> {
        Binding(
            get: { self.choices[categoryId] ?? false },
            set: { self.choices[categoryId] = $0 }
        )
    }

    /// Returns true when the decision was stored. `source` is the layer the button is on; it is
    /// recorded as the consent log's collection method.
    @discardableResult
    public func acceptAll(source: ConsentSource = .banner) async -> Bool {
        await perform { try await $0.acceptAll(source: source) }
    }

    @discardableResult
    public func rejectAll(source: ConsentSource = .banner) async -> Bool {
        await perform { try await $0.rejectAll(source: source) }
    }

    /// Saves the current toggle positions.
    @discardableResult
    public func save() async -> Bool {
        let selection = choices
        return await perform { try await $0.save(selection, source: .preferences) }
    }

    private func perform(_ action: (CookieBeamConsent) async throws -> ConsentState) async -> Bool {
        guard consent.tcfStatus == .dormant || consent.tcfStatus == .notApplicable else {
            // DRAFT-COPY: content lane owns the final failure message.
            lastError = "Privacy choices are unavailable. Please try again."
            return false
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let state = try await action(consent)
            choices = state.choices
            lastError = nil
            return true
        } catch {
            lastError = String(describing: error)
            return false
        }
    }
}

/// A minimal two-layer consent sheet rendered from the published config: a first layer with
/// accept, reject and preferences, and a preferences layer with one toggle per category.
///
/// Accept and reject have the same style and size, as regulators expect refusing to be as
/// easy as accepting. The sheet cannot be swiped away; it closes after a choice, or through the
/// close button when the banner defines a close label.
///
/// ```swift
/// .sheet(isPresented: $showConsent) {
///     ConsentSheet(model: sheetModel) { showConsent = false }
/// }
/// ```
@MainActor
public struct ConsentSheet: View {
    @ObservedObject private var model: ConsentSheetModel
    private let onFinished: () -> Void
    @State private var showPreferences = false

    public init(model: ConsentSheetModel, onFinished: @escaping () -> Void = {}) {
        _model = ObservedObject(wrappedValue: model)
        self.onFinished = onFinished
    }

    public var body: some View {
        NavigationView {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if let close = closeLabel {
                            Button(close) { onFinished() }
                        }
                    }
                }
        }
        .stackNavigationOnPhone()
        .interactiveDismissDisabled()
        .onAppear { model.reload() }
    }

    /// The banner's design from the dashboard (#5953), nil when the config carries none.
    private var design: SheetDesign? { model.config?.appearance.flatMap(SheetDesign.init) }

    private var closeLabel: String? {
        guard let texts = model.config?.texts else { return nil }
        return showPreferences ? texts.preferences.closeLabel : texts.banner.closeLabel
    }

    @ViewBuilder
    private var content: some View {
        if model.consent.tcfStatus != .dormant && model.consent.tcfStatus != .notApplicable {
            ProgressView()
        } else if let config = model.config {
            if showPreferences {
                preferences(config)
            } else {
                firstLayer(config)
            }
        } else {
            ProgressView()
        }
    }

    private func firstLayer(_ config: MobileConfig) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(LimitedHTML.attributedString(config.texts.banner.description))
                        .fixedSize(horizontal: false, vertical: true)
                    policyLinks(config.links)
                    errorText
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
                .foregroundColor(design?.text)
            }
            VStack(spacing: 8) {
                choiceButton(config.texts.banner.acceptAll) { await model.acceptAll() }
                choiceButton(config.texts.banner.rejectAll) { await model.rejectAll() }
                Button(config.texts.banner.showPreferences) { showPreferences = true }
                    .padding(.top, 4)
            }
            .padding()
        }
        // The link tint and background stay on this layer: the navigation bar (title, close action)
        // and the preferences list keep the system look (Appearance.sheetColors).
        .tint(design?.link)
        .background((design?.background ?? Color.clear).ignoresSafeArea(edges: .bottom))
        .navigationTitle(config.texts.banner.title)
    }

    private func preferences(_ config: MobileConfig) -> some View {
        VStack(spacing: 0) {
            List {
                ForEach(config.categories) { category in
                    Toggle(isOn: model.binding(for: category.id)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(category.name).font(.headline)
                            if !category.description.isEmpty {
                                Text(LimitedHTML.attributedString(category.description))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    .disabled(ConsentSheetModel.lockedCategories(config).contains(category.id) || model.isSaving)
                }
                errorText
            }
            VStack(spacing: 8) {
                choiceButton(config.texts.preferences.save) { await model.save() }
                HStack(spacing: 8) {
                    choiceButton(config.texts.preferences.acceptAll) { await model.acceptAll(source: .preferences) }
                    choiceButton(config.texts.preferences.rejectAll) { await model.rejectAll(source: .preferences) }
                }
            }
            .padding()
        }
        .navigationTitle(config.texts.preferences.title)
    }

    @ViewBuilder
    private func policyLinks(_ links: Links) -> some View {
        // Only http(s) and mailto links, like the banner texts (RichText.isSafeUrl).
        if let raw = links.privacyPolicyUrl, RichText.isSafeUrl(raw), let url = URL(string: raw) {
            Link(raw, destination: url).font(.footnote)
        }
        if let raw = links.cookiePolicyUrl, RichText.isSafeUrl(raw), let url = URL(string: raw) {
            Link(raw, destination: url).font(.footnote)
        }
    }

    @ViewBuilder
    private var errorText: some View {
        if let error = model.lastError {
            Text(error).font(.footnote).foregroundColor(.red)
        }
    }

    private func choiceButton(_ title: String, action: @escaping @MainActor () async -> Bool) -> some View {
        Button {
            Task { @MainActor in
                if await action() { onFinished() }
            }
        } label: {
            Text(title).frame(maxWidth: .infinity)
        }
        .modifier(ChoiceButtonStyle(palette: design?.button))
        .disabled(model.isSaving)
    }
}

/// Accept and reject keep one shared style: the banner's primary button when it has a design,
/// else the system's bordered button.
private struct ChoiceButtonStyle: ViewModifier {
    let palette: TcfPalette?
    func body(content: Content) -> some View {
        if let palette {
            content.buttonStyle(TcfActionStyle(palette: palette))
        } else {
            content.buttonStyle(.bordered).controlSize(.large)
        }
    }
}

/// The parts of ``Appearance`` the sheet applies: ``Appearance/sheetColors`` for the first layer's
/// background, text and links; the buttons go through ``TcfPalette/compliant``.
struct SheetDesign {
    let background: Color?
    let text: Color?
    let link: Color?
    let button: TcfPalette?

    init?(_ appearance: Appearance) {
        func rgb(_ hex: String?) -> TcfRGB? { Appearance.rgb(hex).map { TcfRGB(red: $0.red, green: $0.green, blue: $0.blue) } }
        func color(_ value: Appearance.RGB?) -> Color? { value.map { Color(red: $0.red, green: $0.green, blue: $0.blue) } }
        let sheet = appearance.sheetColors
        background = color(sheet.background); text = color(sheet.text); link = color(sheet.link)
        if let buttonBg = rgb(appearance.primaryButton?.background), let buttonFg = rgb(appearance.primaryButton?.text) {
            button = TcfPalette(foreground: buttonFg, background: buttonBg).compliant
        } else {
            button = nil
        }
        if background == nil && link == nil && button == nil { return nil }
    }
}

extension View {
    /// Presents ``ConsentSheet`` as a sheet.
    @MainActor
    public func cookieBeamConsentSheet(isPresented: Binding<Bool>, model: ConsentSheetModel) -> some View {
        sheet(isPresented: isPresented) {
            ConsentSheet(model: model) { isPresented.wrappedValue = false }
        }
    }

    @ViewBuilder
    fileprivate func stackNavigationOnPhone() -> some View {
        #if os(iOS) || os(tvOS)
        navigationViewStyle(.stack)
        #else
        self
        #endif
    }
}
