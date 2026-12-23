#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP09WithdrawalLocationTests: TcfPolicyTest {
    func testPolicy() {
        requireText("tcf-withdrawal", contains: "at any time")
        requireText("tcf-withdrawal", contains: "Settings")
        capture("NW-P09")
    }
}
#endif
