#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP07StandardPurposesTests: TcfPolicyTest {
    func testPolicy() {
        XCTAssertTrue(visible("tcf-initial-standard-texts").exists)
        XCTAssertTrue(visible("tcf-initial-standard-texts").children(matching: .any).count > 0)
        capture("NW-P07")
    }
}
#endif
