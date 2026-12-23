import XCTest
@testable import CookieBeam
final class TcfSessionTests: XCTestCase {
    // android: exclusiveEnabledSessionAndDormantDefault
    func testExclusiveEnabledSessionAndDormantDefault() throws {
        let first = try TcfSession(TcfOptions(enabled: true))
        defer { first.close() }
        XCTAssertEqual(first.status, .dormant)
        XCTAssertNil(first.data)
        XCTAssertThrowsError(try TcfSession(TcfOptions(enabled: true))) { error in
            XCTAssertEqual(error as? CookieBeamConsentError, .tcfAlreadyEnabled)
        }
        let disabled = try TcfSession(TcfOptions())
        disabled.close()
        XCTAssertThrowsError(try TcfSession(TcfOptions(enabled: true)))
        first.close()
        try TcfSession(TcfOptions(enabled: true)).close()
    }
}
