#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP05DataExampleTests: TcfPolicyTest {
    func testPolicy() {
        requireText("tcf-storage-data", contains: "such as")
        capture("NW-P05")
    }
}
#endif
