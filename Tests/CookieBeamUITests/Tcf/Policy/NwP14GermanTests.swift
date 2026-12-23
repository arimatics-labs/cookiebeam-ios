#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
@MainActor
final class NwP14GermanTests: TcfPolicyTest {
    override func setUpWithError() throws {
        app.launchEnvironment["COOKIEBEAM_TCF_LANGUAGE"] = "de"
        try super.setUpWithError()
    }
    func testOfficialGermanNames() {
        openSecondary()
        XCTAssertEqual(visible("tcf-purpose-name-1").label, "Speichern von oder Zugriff auf Informationen auf einem Endgerät")
        capture("NW-P14-de")
    }
}
#endif
