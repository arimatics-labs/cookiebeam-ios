#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP26LiClaimLinkTests: TcfPolicyTest {
    func testPolicy() {
        openLi()
        let vendor = firstLiVendor()
        visible("tcf-li-vendor-detail-\(vendor)").tap()
        XCTAssertTrue(visible("tcf-vendor-li-\(vendor)").exists)
        capture("NW-P26")
    }
}
#endif
