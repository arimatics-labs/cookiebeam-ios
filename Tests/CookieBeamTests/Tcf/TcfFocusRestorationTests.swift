import XCTest
@testable import CookieBeam

final class TcfFocusRestorationTests: XCTestCase {
    // ios-only: host focus returns only after the native modal has actually dismissed.
    func testHostFocusReturnsOnceAfterDismissalAndOnEveryReopen() {
        var focus = TcfFocusRestoration()
        XCTAssertFalse(focus.dismissed(hasActivePresentation: false), "No modal has opened")
        focus.presented()
        XCTAssertFalse(focus.dismissed(hasActivePresentation: true), "Never steal modal focus")
        XCTAssertTrue(focus.dismissed(hasActivePresentation: false), "Restore the remote's host entry point")
        XCTAssertFalse(focus.dismissed(hasActivePresentation: false), "Duplicate callbacks must not steal focus")
        focus.presented()
        XCTAssertTrue(focus.dismissed(hasActivePresentation: false), "Closing reopened preferences restores focus too")
    }
    // ios-only: a replacement layer must retain the pending host handoff until it closes.
    func testReplacementPresentationDefersFocusRestoration() {
        var focus = TcfFocusRestoration()
        focus.presented()
        focus.presented()
        XCTAssertFalse(focus.dismissed(hasActivePresentation: true))
        XCTAssertTrue(focus.dismissed(hasActivePresentation: false))
    }
}
