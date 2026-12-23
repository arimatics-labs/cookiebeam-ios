#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP29UnmodifiedIllustrationsTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary(); visible("tcf-purpose-detail-1").tap()
        XCTAssertTrue(visible("tcf-examples-1").exists)
        // Exact strings are asserted against GVL JSON by TcfLayerRenderingTests.
        capture("NW-P29")
    }
}
#endif
