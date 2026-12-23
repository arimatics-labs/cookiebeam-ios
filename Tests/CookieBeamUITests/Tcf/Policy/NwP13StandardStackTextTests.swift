#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP13StandardStackTextTests: TcfPolicyTest {
    func testPolicy() {
        XCTAssertTrue(visible("tcf-initial-standard-texts").exists)
        // Exact stack text and UseNonStandardTexts are verified by platform model/key tests.
        capture("NW-P13")
    }
}
#endif
