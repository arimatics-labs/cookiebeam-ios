#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP21InitialDefaultsTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        let consent = visible("tcf-consent-purpose-1")
        XCTAssertEqual(consent.value as? String, "0")
        let feature = visible("tcf-special-feature-1")
        XCTAssertEqual(feature.value as? String, "0")
        visible("tcf-li-link").tap()
        XCTAssertEqual(visible("tcf-object-purpose-2").value as? String, "0")
        capture("NW-P21")
    }
}
#endif
