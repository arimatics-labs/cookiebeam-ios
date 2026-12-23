#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP14OfficialNamesTests: TcfPolicyTest {
    func testPolicy() {
        openSecondary()
        XCTAssertEqual(visible("tcf-purpose-name-1").label, "Store and/or access information on a device")
        capture("NW-P14")
    }
}
#endif
