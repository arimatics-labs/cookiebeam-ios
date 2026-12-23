#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP06VendorLinkTests: TcfPolicyTest {
    func testPolicy() {
        _ = visible("tcf-vendors-link")
        capture("NW-P06", suffix: "-link")
        visible("tcf-vendors-link").tap()
        XCTAssertTrue(visible("tcf-vendors").exists)
        capture("NW-P06")
    }
}
#endif
