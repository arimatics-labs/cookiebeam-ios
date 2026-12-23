#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP16SeparateNonTcfVendorsTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        clearOfActionBar = true
        XCTAssertTrue(visible("tcf-other-vendors").exists)
        XCTAssertFalse(app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'tcf-other-consent-'")).count > 0)
        capture("NW-P16")
    }
}
#endif
