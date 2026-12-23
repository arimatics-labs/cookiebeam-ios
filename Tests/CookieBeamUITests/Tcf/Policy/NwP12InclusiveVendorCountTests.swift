#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP12InclusiveVendorCountTests: TcfPolicyTest {
    func testPolicy() {
        let text = visible("tcf-vendor-count").label
        XCTAssertTrue(text.contains(where: { $0.isNumber }))
        capture("NW-P12", suffix: "-count")
        visible("tcf-vendors-link").tap()
        XCTAssertTrue(visible("tcf-vendors").exists)
        // Exact count including non-TCF vendors is pinned in the shared LayerModels integration tests.
        capture("NW-P12")
    }
}
#endif
