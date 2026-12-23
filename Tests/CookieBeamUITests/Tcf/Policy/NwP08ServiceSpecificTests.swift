#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP08ServiceSpecificTests: TcfPolicyTest {
    func testPolicy() {
        requireText("tcf-scope", contains: "this app")
        capture("NW-P08")
    }
}
#endif
