#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT12DeletedVendorsTests: TcfPlatformTest {
    func testDeletedAndUnassignedVendorsNeverReceiveSignals() throws {
        _ = try launch(); _ = try act(.acceptAll)
        let data = try XCTUnwrap(lifecycle.data)
        for ids in [data.vendorConsents, data.vendorLegitimateInterests, data.disclosedVendors] {
            XCTAssertFalse(ids.contains(4)); XCTAssertFalse(ids.contains(99))
        }
    }
}
#endif
