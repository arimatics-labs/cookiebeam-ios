#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT09LiForbiddenPurposesTests: TcfPlatformTest {
    func testForbiddenPurposesNeverHaveAnLiSignal() throws {
        _ = try launch(); _ = try act(.acceptAll)
        let data = try XCTUnwrap(lifecycle.data)
        XCTAssertTrue(data.purposeLegitimateInterests.isDisjoint(with: [1,3,4,5,6]))
        let bits = Array(try XCTUnwrap(UserDefaults.standard.string(forKey: "IABTCF_PurposeLegitimateInterests")))
        for purpose in [1,3,4,5,6] { XCTAssertEqual(bits[purpose - 1], "0") }
    }
}
#endif
