#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT08MaxVendorIdTests: TcfPlatformTest {
    func testVendorSignalsNeverExceedLoadedGvl() throws {
        _ = try launch(); _ = try act(.acceptAll)
        let maximum = try TcfFixture.gvl().vendors.keys.compactMap(Int.init).max()!
        let data = try XCTUnwrap(lifecycle.data)
        XCTAssertTrue(data.vendorConsents.union(data.vendorLegitimateInterests).allSatisfy { $0 <= maximum })
    }
}
#endif
