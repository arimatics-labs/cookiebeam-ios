#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT10CreatedEqualsLastUpdatedTests: TcfPlatformTest {
    func testCreatedAndUpdatedAreEqualAfterEveryAction() throws {
        _ = try launch()
        for action in [TcfAction.acceptAll, .rejectAll, .objectAll] {
            let data = try codec.call("decode", act(action, screen: 2).tcString)
            XCTAssertEqual((data["dayMs"] as? NSNumber)?.int64Value, (data["lastUpdatedMs"] as? NSNumber)?.int64Value)
        }
    }
}
#endif
