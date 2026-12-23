import XCTest
@testable import CookieBeam
@testable import CookieBeamUI

@MainActor
final class TcfActionRoutingTests: XCTestCase {
    func testInitialActionsUseScreenOneAndFinishOnlyOnSuccess() async {
        for action in [TcfAction.acceptAll, .rejectAll] {
            var screens: [Int] = []; var finished = 0
            let model = TcfUiSession(snapshot: Self.snapshot(), reopened: false, isCurrent: { true },
                commit: { _, screen in screens.append(screen) }, finish: { finished += 1 })
            await model.perform(action, screen: 1)
            XCTAssertEqual(screens, [1]); XCTAssertEqual(finished, 1)
        }
    }
    func testStaleDraftAndFailedWriteCannotDismiss() async {
        var commits = 0; var finished = false
        let stale = TcfUiSession(snapshot: Self.snapshot(), reopened: false, isCurrent: { false },
            commit: { _, _ in commits += 1 }, finish: { finished = true })
        await stale.perform(.acceptAll, screen: 1)
        XCTAssertEqual(commits, 0); XCTAssertTrue(stale.failed); XCTAssertFalse(finished)
        let broken = TcfUiSession(snapshot: Self.snapshot(), reopened: false, isCurrent: { true },
            commit: { _, _ in throw CocoaError(.fileWriteUnknown) }, finish: { finished = true })
        await broken.perform(.rejectAll, screen: 1)
        XCTAssertTrue(broken.failed); XCTAssertFalse(finished)
    }
    static func snapshot() -> TcfPresentation {
        .init(revision: "scope-1", displayLanguage: "en", vendorCount: 4, lifetimeDays: 365, privacyChoicesLocation: "Settings → Privacy choices")
    }
}
