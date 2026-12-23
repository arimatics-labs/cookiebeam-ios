#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP20SpecialFeatureOptInsTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        XCTAssertTrue(visible("tcf-special-feature-1").exists)
        XCTAssertFalse(app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'tcf-special-purpose-'")).count > 0)
        XCTAssertFalse(app.switches.matching(NSPredicate(format: "identifier BEGINSWITH 'tcf-feature-'")).count > 0)
        capture("NW-P20")
    }
}
#endif
