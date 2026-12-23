#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT13DisclosedVendorsSegmentTests: TcfPlatformTest {
    func testDisclosedSegmentMatchesTheLayerIncludingSpecialPurposeOnlyVendors() throws {
        _ = try launch(); let record = try act(.rejectAll)
        let expected = Set(try LayerModels.initial(TcfFixture.config(), TcfFixture.gvl()).vendorIds)
        XCTAssertEqual(lifecycle.data?.disclosedVendors, expected)
        XCTAssertEqual(try codec.decode(record.tcString).choices.disclosedVendors, expected)
        XCTAssertTrue(expected.contains(3))
    }
}
#endif
