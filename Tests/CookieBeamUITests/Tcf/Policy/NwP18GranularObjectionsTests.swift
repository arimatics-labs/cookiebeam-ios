#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP18GranularObjectionsTests: TcfPolicyTest {
    func testPolicy() {
        openLi()
        XCTAssertTrue(visible("tcf-object-purpose-2").exists)
        let vendor = firstLiVendor()
        XCTAssertTrue(visible("tcf-object-vendor-\(vendor)").exists)
        capture("NW-P18")
    }
}
#endif
