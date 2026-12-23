import Foundation
import XCTest
@testable import CookieBeam
final class CmpIdentityTests: XCTestCase {
    // android: everyBannerResolvesTheRegisteredMobileCmpId
    func testEveryBannerResolvesTheRegisteredMobileCmpId() {
        // IAB lists CMP 526 for "Native App (Mobile)" since 2026-12-17 (#4561 step 4, #6316).
        XCTAssertEqual(CmpIdentity.COOKIEBEAM_CMP_ID, 526)
        for banner in ["00000000-0000-4000-8000-000000000000", "unknown"] + Array(CmpIdentity.VALIDATION_BANNER_IDS) {
            for slug in ["production", "default", "staging", "Bad_Slug"] { for production in [true, false] {
                XCTAssertEqual(CmpIdentity.resolve(banner, slug, production, tv: false), 526)
            } }
        }
    }
    // android: aTvDeviceNeverGets526UntilIabListsTheCtvEnvironment
    func testATvDeviceNeverGets526UntilIabListsTheCtvEnvironment() throws {
        // Apple TV differs from Android TV: the validation banner is dormant too (see CmpIdentity.swift).
        // IAB cmp-list (2026-12-17) lists 526 for Web and Native App (Mobile), not CTV.
        XCTAssertFalse(CmpIdentity.CTV_REGISTERED)
        for banner in ["00000000-0000-4000-8000-000000000000"] + Array(CmpIdentity.VALIDATION_BANNER_IDS) {
            for slug in ["production", "default", "staging"] { for production in [true, false] {
                XCTAssertNil(CmpIdentity.resolve(banner, slug, production, tv: true))
            } }
        }
        #if os(tvOS)
        XCTAssertTrue(CmpIdentity.isTelevision)
        #else
        XCTAssertFalse(CmpIdentity.isTelevision)
        #endif
        let root = Fixtures.sdksDirectory.deletingLastPathComponent()
        let native = try String(contentsOf: root.appendingPathComponent("lib/cookiebeam-tcf/src/in-app/native-cmp-identity.ts"), encoding: .utf8)
        XCTAssertTrue(native.contains("CTV_REGISTERED: boolean = \(CmpIdentity.CTV_REGISTERED);"))
    }
    // android: identityFailsClosed
    func testIdentityFailsClosed() {
        XCTAssertNil(CmpIdentity.resolve("unknown", "staging", false, nil))
        XCTAssertEqual(CmpIdentity.resolve("owned", "production", false, nil, ["owned"]), 4094)
        XCTAssertEqual(CmpIdentity.resolve("owned", "default", false, nil, ["owned"]), 4094)
        XCTAssertEqual(CmpIdentity.resolve("owned", "staging", true, nil, ["owned"]), 4094)
        XCTAssertEqual(CmpIdentity.resolve("owned", "staging", false, nil, ["owned"]), 4094)
        XCTAssertEqual(CmpIdentity.resolve("owned", "staging", false, 2, ["owned"]), 2)
        XCTAssertNil(CmpIdentity.resolve("owned", "staging", false, 4094, ["owned"]))
        XCTAssertNil(CmpIdentity.resolve("owned", "staging", false, 1, ["owned"]))
    }
    // android: webConstantsAndValidationBoundaryStayInParity
    func testWebConstantsAndValidationBoundaryStayInParity() throws {
        let root = Fixtures.sdksDirectory.deletingLastPathComponent()
        let web = try String(contentsOf: root.appendingPathComponent("lib/tcf-identity/cmp-identity.ts"), encoding: .utf8)
        let native = try String(contentsOf: root.appendingPathComponent("lib/cookiebeam-tcf/src/in-app/native-cmp-identity.ts"), encoding: .utf8)
        // Web and native share CMP 526; the bundled Apple engine's identity module holds the same value.
        let id = try XCTUnwrap(CmpIdentity.COOKIEBEAM_CMP_ID)
        XCTAssertTrue(web.contains("COOKIEBEAM_CMP_ID: number | null = \(id);"))
        XCTAssertTrue(native.contains("COOKIEBEAM_CMP_ID: number | null = \(id);"))
        XCTAssertTrue(web.contains("COOKIEBEAM_CMP_VERSION = \(CmpIdentity.COOKIEBEAM_CMP_VERSION);"))
        let list = try XCTUnwrap(web.components(separatedBy: "VALIDATION_BANNER_IDS: readonly string[] = [").dropFirst().first).components(separatedBy: "];")[0]
        let regex = try NSRegularExpression(pattern: "'([^']+)'")
        let range = NSRange(list.startIndex..., in: list)
        let banners = Set(regex.matches(in: list, range: range).map { (list as NSString).substring(with: $0.range(at: 1)) })
        XCTAssertFalse(banners.isEmpty)
        // Native allow-lists the same validation banners as the web (#4561, IAB non-web evidence).
        XCTAssertEqual(CmpIdentity.VALIDATION_BANNER_IDS, banners)
        for banner in banners { for slug in ["production", "default", "staging", "release-2"] { for production in [true, false] {
            XCTAssertEqual(CmpIdentity.resolve(banner, slug, production), 526)
            XCTAssertEqual(CmpIdentity.resolve(banner, slug, production, nil, banners), 4094)
        } } }
        for slug in ["", "Prod", "-bad", "bad_thing", "bad\n"] {
            XCTAssertNil(CmpIdentity.resolve(try XCTUnwrap(banners.first), slug, false, nil, banners))
        }
    }
}
