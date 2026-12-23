#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP10EqualActionsPresentTests: TcfPolicyTest {
    func testPolicy() {
        for id in ["tcf-accept", "tcf-reject", "tcf-manage"] {
            XCTAssertTrue(app.buttons[id].isHittable)
            XCTAssertGreaterThanOrEqual(app.buttons[id].frame.height, 44)
        }
        capture("NW-P10")
    }
}
#endif
