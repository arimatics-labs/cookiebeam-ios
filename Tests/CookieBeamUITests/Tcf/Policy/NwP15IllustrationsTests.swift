#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP15IllustrationsTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        visible("tcf-purpose-detail-1").tap()
        XCTAssertTrue(visible("tcf-examples-1").exists)
        capture("NW-P15")
    }
}
#endif
