#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP30OwnStorageDisclosureTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        requireText("tcf-storage-disclosure", contains: "days")
        requireText("tcf-storage-disclosure", contains: "IABTCF_TCString")
        requireText("tcf-storage-disclosure", contains: "private record")
        capture("NW-P30")
    }
}
#endif
