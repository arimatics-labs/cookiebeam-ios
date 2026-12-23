#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP01InitialCoverageTests: TcfPolicyTest {
    func testPolicy() {
        let layer = app.otherElements["tcf-initial"]
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(layer.frame.width * layer.frame.height / (window.width * window.height), 0.90)
        XCTAssertFalse(app.staticTexts["vendor-running"].exists)
        layer.swipeDown()
        XCTAssertTrue(layer.exists)
        XCTAssertFalse(app.buttons["tcf-close"].exists)
        capture("NW-P01")
    }
}
#endif
