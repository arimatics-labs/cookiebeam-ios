#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT11ImpreciseTimestampsTests: TcfPlatformTest {
    func testUtcDayBoundariesAndExtremeTimeZones() throws {
        for now in [1609459199999, 1609459200000, 1609502340000, 1609588740000] as [Int64] {
            _ = try launch(now: now)
            let data = try codec.call("decode", act(.acceptAll, now: now).tcString)
            XCTAssertEqual((data["dayMs"] as? NSNumber)?.int64Value, now / 86400000 * 86400000)
            XCTAssertEqual((data["lastUpdatedMs"] as? NSNumber)?.int64Value, now / 86400000 * 86400000)
        }
    }
}
#endif
