#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP03DeviceStorageTests: TcfPolicyTest {
    func testPolicy() {
        requireText("tcf-storage-data", contains: "device")
        requireText("tcf-storage-data", contains: "store")
        requireText("tcf-vendor-count", contains: "partners")
        capture("NW-P03")
    }
}
#endif
