#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP11EqualProminenceTests: TcfPolicyTest {
    func testPolicy() {
        let accept = app.buttons["tcf-accept"].frame
        for id in ["tcf-reject", "tcf-manage"] {
            XCTAssertEqual(app.buttons[id].frame.width, accept.width, accuracy: 1)
            XCTAssertEqual(app.buttons[id].frame.height, accept.height, accuracy: 1)
        }
        // TcfAppearanceTests checks resolved RGB contrast and the common style. UI screenshot is the visual gate.
        capture("NW-P11")
    }
}
#endif
