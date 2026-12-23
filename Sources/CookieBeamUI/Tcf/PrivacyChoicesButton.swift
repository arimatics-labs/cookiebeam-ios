import SwiftUI

/// Put this in the top-level app settings. The model chooses the TCF secondary
/// layer or ordinary category preferences; this button never changes consent.
@MainActor
public struct PrivacyChoicesButton: View {
    @ObservedObject private var model: TcfConsentModel
    #if os(tvOS)
    @FocusState private var focused: Bool
    #endif
    public init(model: TcfConsentModel) { self.model = model }
    public var body: some View {
        #if os(tvOS)
        control
            .focused($focused)
            .onChange(of: model.hostFocusRevision) { _ in focused = true }
        #else
        control
        #endif
    }
    private var control: some View {
        Button(model.presentationSnapshot?()?.text("title") ?? TcfCopy.fallback["title"]!) {
            model.presentPrivacyChoices()
        }.frame(minHeight: 44).accessibilityIdentifier("privacy-choices")
    }
}
