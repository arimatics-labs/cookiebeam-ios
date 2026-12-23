import Foundation
import SwiftUI
import CookieBeam

#if DEBUG
/// Debug-only device-test hook for wrapper hosts whose test runner is not XCTest (the Flutter
/// example's `integration_test` parity driver). It is compiled out of Release builds.
///
/// `flutter test` starts the app without XCTest, so SwiftUI may vend no accessibility elements and
/// activating them does not reliably run a button's action. This hook runs the *same* session
/// method the SDK's own button runs (`TcfUiSession.perform`, `save`, `back`), so a choice goes
/// through the SDK's real commit path and key writes. Only the input mechanism differs from a tap.
///
/// It can act only on the layer that is open on screen, only on a control that layer shows, and
/// not while a save is in flight (the buttons are disabled then). It cannot set consent, identity,
/// clock or storage, and it has no action the visible layer does not offer.
@MainActor
public enum TcfDebugDriver {
    private struct WeakModel { weak var model: TcfConsentModel? }
    private static var models: [WeakModel] = []

    static func register(_ model: TcfConsentModel) {
        models.removeAll { $0.model == nil }
        models.append(WeakModel(model: model))
    }

    /// Whether the open layer shows the control or container with this accessibility identifier.
    public static func isShown(_ identifier: String) -> Bool {
        guard let session = openSession() else { return false }
        return containers(session).contains(identifier) || controls(session)[identifier] != nil
    }

    /// Runs the action of the control with this accessibility identifier, exactly as its button
    /// does. Returns false when the open layer shows no such control or the control is disabled.
    public static func activate(_ identifier: String) -> Bool {
        guard let session = openSession(), !session.saving, let action = controls(session)[identifier] else { return false }
        action()
        return true
    }

    /// The session of a TCF layer the model presents and SwiftUI has put on screen.
    private static func openSession() -> TcfUiSession? {
        for model in models.compactMap(\.model) where model.tcfPresented && model.debugLayersOnScreen > 0 {
            if let session = model.session { return session }
        }
        return nil
    }

    private static func containers(_ session: TcfUiSession) -> Set<String> {
        switch session.page {
        case .initial: return ["tcf-initial"]
        case .secondary, .vendors: return ["tcf-secondary"]
        case .legitimateInterest: return []
        }
    }

    /// Mirrors the action bars of `TcfInitialLayer` and `TcfSecondaryLayer`: the same identifiers,
    /// the same visibility conditions and the same calls, including the screen number.
    /// Change this table whenever those action bars change.
    private static func controls(_ session: TcfUiSession) -> [String: () -> Void] {
        switch session.page {
        case .initial:
            return [
                "tcf-accept": { Task { await session.perform(.acceptAll, screen: 1) } },
                "tcf-reject": { Task { await session.perform(.rejectAll, screen: 1) } },
                "tcf-manage": { session.page = .secondary },
            ]
        case .secondary, .vendors:
            var controls: [String: () -> Void] = [
                "tcf-save": { Task { await session.save() } },
                "tcf-accept": { Task { await session.perform(.acceptAll, screen: 2) } },
                "tcf-reject": { Task { await session.perform(.rejectAll, screen: 2) } },
            ]
            if session.reopened {
                controls["tcf-withdraw"] = { Task { await session.perform(.withdrawAll, screen: 2) } }
            }
            controls[session.reopened && session.page == .secondary ? "tcf-close" : "tcf-back"] = { session.back() }
            return controls
        case .legitimateInterest:
            return [:]
        }
    }
}
#endif

extension View {
    /// Debug builds record whether the TCF layer is on screen, for `TcfDebugDriver`. No-op in Release.
    @MainActor @ViewBuilder func tcfDebugOnScreen(_ model: TcfConsentModel) -> some View {
        #if DEBUG
        onAppear { model.debugLayersOnScreen += 1 }.onDisappear { model.debugLayersOnScreen = max(0, model.debugLayersOnScreen - 1) }
        #else
        self
        #endif
    }
}
