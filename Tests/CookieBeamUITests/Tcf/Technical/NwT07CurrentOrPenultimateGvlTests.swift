#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT07CurrentOrPenultimateGvlTests: TcfPlatformTest {
    func testStaleMissingFutureAndOfflineGvlCannotAuthorizeAWrite() throws {
        for fetched in [nil, TcfFixture.now + 1, TcfFixture.now - 604800001] as [Int64?] {
            let status = lifecycle.refresh(try TcfFixture.config(), try TcfFixture.gvl(), now: TcfFixture.now, fetchedAt: fetched, latest: 100)
            XCTAssertEqual(status.status, .notReady)
            let before = try publicValues(); XCTAssertThrowsError(try act(.acceptAll)); XCTAssertEqual(try publicValues(), before)
        }
        let old = lifecycle.refresh(try TcfFixture.config(), try TcfFixture.gvl(), now: TcfFixture.now, fetchedAt: TcfFixture.now, latest: 102)
        XCTAssertEqual(old.status, .notReady); XCTAssertThrowsError(try act(.acceptAll))
        XCTAssertEqual(lifecycle.refresh(try TcfFixture.config(), try TcfFixture.gvl(), now: TcfFixture.now, fetchedAt: TcfFixture.now, latest: 101).status, .awaitingAction)
    }
}
#endif
