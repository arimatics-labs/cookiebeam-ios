#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP31SettingsRouteTests: TcfPolicyTest {
    func testPolicy() {
        app.buttons["tcf-accept"].tap()
        XCTAssertTrue(app.buttons["privacy-choices"].waitForExistence(timeout: 10))
        capture("NW-P31", suffix: "-settings")
        app.buttons["privacy-choices"].tap()
        XCTAssertTrue(app.otherElements["tcf-secondary"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["tcf-withdraw"].isHittable, "Withdraw must be within two taps of top-level settings")
        capture("NW-P31")
    }
}
#endif
