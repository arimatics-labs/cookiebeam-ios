#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP19VendorDetailTests: TcfPolicyTest {
    func testPolicy() {
        visible("tcf-vendors-link").tap()
        visible("tcf-vendor-detail-1").tap()
        for id in ["purposes", "specialPurposes", "features", "specialFeatures", "legalBases", "retention", "dataCategories", "storageDuration", "nonCookieAccess"] {
            XCTAssertTrue(visible("tcf-vendor-1-" + id).exists)
        }
        XCTAssertTrue(visible("tcf-vendor-privacy-1").exists)
        XCTAssertTrue(visible("tcf-consent-vendor-1").exists)
        capture("NW-P19")
    }
}
#endif
