#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP17LiNoticeAndRouteTests: TcfPolicyTest {
    func testPolicy() {
        requireText("tcf-li-notice", contains: "legitimate interest")
        requireText("tcf-li-notice", contains: "object")
        capture("NW-P17", suffix: "-notice")
        openLi()
        capture("NW-P17")
    }
}
#endif
