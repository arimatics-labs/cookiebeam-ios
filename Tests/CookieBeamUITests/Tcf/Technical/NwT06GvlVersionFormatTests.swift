#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT06GvlVersionFormatTests: TcfPlatformTest {
    func testEncodedVersionIsPositiveAndNoNewerThanKnownGvl() throws {
        _ = try launch(); let record = try act(.acceptAll)
        let decoded = try codec.call("decode", record.tcString)
        let version = try XCTUnwrap(decoded["vendorListVersion"] as? Int)
        XCTAssertGreaterThan(version, 0); XCTAssertLessThanOrEqual(version, 100)
    }
}
#endif
