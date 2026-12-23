#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP23ObjectAllTests: TcfPolicyTest {
    func testPolicy() {
        openLi()
        let purpose = visible("tcf-object-purpose-2")
        flip(purpose); XCTAssertEqual(purpose.value as? String, "1")
        capture("NW-P23")
        app.buttons["tcf-object-all"].tap()
        // The layer closes once the objection is saved. `waitForExistence` answers true at once while
        // the layer is still up, so with the full vendor list (run 47321530568) this failed on timing.
        let layer = app.otherElements["tcf-li"], deadline = Date().addingTimeInterval(15)
        while layer.exists && Date() < deadline { Thread.sleep(forTimeInterval: 0.2) }
        XCTAssertFalse(layer.exists)
        // The real platform assertion also decodes the saved LI vectors (T107-I).
        capture("NW-P23", suffix: "-after")
    }
}
#endif
