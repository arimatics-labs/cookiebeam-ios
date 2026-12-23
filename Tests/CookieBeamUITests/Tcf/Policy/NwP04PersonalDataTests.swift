#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP04PersonalDataTests: TcfPolicyTest {
    func testPolicy() {
        requireText("tcf-storage-data", contains: "personal data")
        capture("NW-P04")
    }
}
#endif
