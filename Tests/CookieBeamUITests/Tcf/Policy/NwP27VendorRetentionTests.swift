#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP27VendorRetentionTests: TcfPolicyTest {
    func testPolicy() {
        visible("tcf-vendors-link").tap(); visible("tcf-vendor-detail-1").tap()
        XCTAssertTrue(visible("tcf-vendor-1-retention").exists)
        capture("NW-P27")
    }
}
#endif
