#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeam
final class NwT01AffirmativeActionTests: TcfPlatformTest {
    func testOnlyEarlyKeysExistBeforeAnAffirmativeAction() throws {
        XCTAssertNil(UserDefaults.standard.object(forKey: "IABTCF_gdprApplies"))
        XCTAssertEqual(try launch().status, .awaitingAction)
        XCTAssertEqual(Set(try publicValues().keys), ["IABTCF_CmpSdkID", "IABTCF_CmpSdkVersion", "IABTCF_gdprApplies"])
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "IABTCF_gdprApplies"), 1)
        let before = try publicValues()
        _ = try launch() // cached restart does not manufacture an affirmative action
        XCTAssertEqual(try publicValues(), before)
        XCTAssertNil(lifecycle.data?.tcString)
    }
}
#endif
