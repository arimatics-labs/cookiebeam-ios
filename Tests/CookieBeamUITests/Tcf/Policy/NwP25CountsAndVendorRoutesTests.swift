#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP25CountsAndVendorRoutesTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        XCTAssertTrue(visible("tcf-consent-count-2").exists)
        XCTAssertTrue(visible("tcf-li-count-2").exists)
        capture("NW-P25", suffix: "-counts")
        visible("tcf-consent-count-2").tap()
        XCTAssertTrue(visible("tcf-filtered-vendors").exists)
        capture("NW-P25")
    }
}
#endif
