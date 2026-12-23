#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP32WithdrawTests: TcfPolicyTest {
    func testPolicy() {
        app.buttons["tcf-accept"].tap()
        XCTAssertTrue(app.buttons["privacy-choices"].waitForExistence(timeout: 10))
        app.buttons["privacy-choices"].tap()
        let withdraw = app.buttons["tcf-withdraw"]
        XCTAssertTrue(withdraw.waitForExistence(timeout: 5))
        XCTAssertEqual(withdraw.frame.width, app.buttons["tcf-accept"].frame.width, accuracy: 1)
        XCTAssertEqual(withdraw.frame.height, app.buttons["tcf-accept"].frame.height, accuracy: 1)
        capture("NW-P32")
        withdraw.tap()
        XCTAssertTrue(app.staticTexts["vendor-stopped"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["vendor-running"].exists)
    }
}
#endif
