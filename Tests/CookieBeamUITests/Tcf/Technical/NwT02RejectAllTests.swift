#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT02RejectAllTests: TcfPlatformTest {
    func testRejectKeepsPaddedConsentZerosAndEligibleLi() throws {
        _ = try launch(); _ = try act(.rejectAll)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_PurposeConsents"), "00000000000")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_SpecialFeaturesOptIns"), "00")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_VendorConsents"), "00000")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_DisclosedVendors"), "11101")
        XCTAssertFalse(lifecycle.data!.purposeLegitimateInterests.isEmpty)
        _ = try act(.objectAll, screen: 2)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "IABTCF_VendorLegitimateInterests"), "00000")
    }
}
#endif
