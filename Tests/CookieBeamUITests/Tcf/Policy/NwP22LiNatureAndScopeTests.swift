#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP22LiNatureAndScopeTests: TcfPolicyTest {
    func testPolicy() {
        openLi()
        requireText("tcf-li-explanation", contains: "data")
        XCTAssertTrue(visible("tcf-li-purpose-description-2").exists)
        requireText("tcf-li-scope", contains: "this app")
        capture("NW-P22")
    }
}
#endif
