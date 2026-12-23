#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP02DistinctPurposeTests: TcfPolicyTest {
    func testPolicy() {
        // Offline the sample serves the fixture title; live it is whatever the validation banner
        // publishes (run 47321530568: "Cookie Consent"), so only its presence can be asserted.
        let title = visible("tcf-title").label
        if Self.submission { XCTAssertEqual(title, "We use cookies") }
        XCTAssertFalse(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        XCTAssertNotEqual(visible("tcf-title").label, "Privacy policy")
        capture("NW-P02")
    }
}
#endif
