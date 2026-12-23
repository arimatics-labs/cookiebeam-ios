#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT05RegistrationTests: TcfPlatformTest {
    func testEveryBannerResolvesTheRegisteredCmpId() {
        // IAB Europe lists CMP 526 for "Native App (Mobile)" since 2026-12-17 (#4561 step 4, #6316): every
        // banner, customer or validation, resolves 526 on every environment. The provisional identity 4094,
        // under which the IAB non-web evidence pack was generated (contract C6), is reachable only with an
        // explicit nil production ID and only for allow-listed banners. Mirrors the Android lane.
        let banner = "2a7ccf5b-eecd-457d-b09e-684195483e6b"
        XCTAssertEqual(CmpIdentity.COOKIEBEAM_CMP_ID, 526)
        XCTAssertEqual(CmpIdentity.VALIDATION_BANNER_IDS, [banner])
        for (slug, production) in [("staging", false), ("production", true), ("default", true)] {
            XCTAssertEqual(CmpIdentity.resolve(banner, slug, production), 526)
            XCTAssertEqual(CmpIdentity.resolve("ordinary-publisher", slug, production), 526)
            XCTAssertEqual(CmpIdentity.resolve(banner, slug, production, nil, [banner]), 4094)
            XCTAssertNil(CmpIdentity.resolve("ordinary-publisher", slug, production, nil, [banner]))
        }
    }
}
#endif
