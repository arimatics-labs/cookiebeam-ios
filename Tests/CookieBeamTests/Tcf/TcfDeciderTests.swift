import XCTest
@testable import CookieBeam
final class TcfDeciderTests: XCTestCase {
    // android: freshnessAndDiscardReasons
    func testFreshnessAndDiscardReasons() {
        let now: Int64 = 1609459200000
        let valid = TcfDecisionInput(cmpId: 2, gdprApplies: true, gvlVersion: 100, latestVersion: 100, fetchedAt: now, now: now, lifetimeDays: 365, recordValid: true, recordCmpId: 2, policy: 5, recordPolicy: 5, disclosed: [1], storedDisclosed: [1], savedAt: now)
        XCTAssertEqual(TcfDecider.decide(valid).status, .current)
        var i = valid; i.cmpId = nil; XCTAssertEqual(TcfDecider.decide(i).status, .dormant)
        i = valid; i.gdprApplies = false; XCTAssertEqual(TcfDecider.decide(i).status, .notApplicable)
        for fetched in ([nil, now + 1, now - 604800001] as [Int64?]) {
            i = valid; i.fetchedAt = fetched; XCTAssertEqual(TcfDecider.decide(i).status, .notReady)
        }
        i = valid; i.fetchedAt = now - 604800000; XCTAssertEqual(TcfDecider.decide(i).status, .current)
        i = valid; i.recordCmpId = 3; XCTAssertEqual(TcfDecider.decide(i).reason, "cmp-id")
        i = valid; i.recordPolicy = 4; XCTAssertEqual(TcfDecider.decide(i).reason, "policy-version")
        i = valid; i.disclosed = [1, 2]; XCTAssertEqual(TcfDecider.decide(i).reason, "vendor-scope")
        i = valid; i.savedAt = now - 366 * 86400000; XCTAssertEqual(TcfDecider.decide(i).reason, "expired")
        i = valid; i.recordValid = false; XCTAssertEqual(TcfDecider.decide(i).reason, "corrupt")
        i = valid; i.savedAt = Int64.min; XCTAssertEqual(TcfDecider.decide(i).reason, "expired")
        i = valid; i.fetchedAt = Int64.min; XCTAssertEqual(TcfDecider.decide(i).status, .notReady)
        i = valid; i.latestVersion = Int.min; XCTAssertEqual(TcfDecider.decide(i).status, .notReady)
        i = valid; i.now = -1; XCTAssertEqual(TcfDecider.decide(i).status, .notReady)
        i = valid; i.privateReadable = false; XCTAssertFalse(TcfDecider.decide(i).mayWrite)
    }
}
