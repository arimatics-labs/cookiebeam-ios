#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP28VendorDataCategoriesTests: TcfPolicyTest {
    func testPolicy() {
        visible("tcf-vendors-link").tap(); visible("tcf-vendor-detail-1").tap()
        XCTAssertTrue(visible("tcf-vendor-1-dataCategories").exists)
        capture("NW-P28")
    }
}
#endif
