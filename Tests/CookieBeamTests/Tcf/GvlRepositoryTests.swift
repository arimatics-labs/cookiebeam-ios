import XCTest
@testable import CookieBeam
final class GvlRepositoryTests: XCTestCase {
    // android: revalidationOfflineAndSnapshotBounds
    func testRevalidationOfflineAndSnapshotBounds() throws {
        let body = #"{"vendorListVersion":100,"tcfPolicyVersion":5,"vendors":{},"purposes":{},"specialFeatures":{}}"#
        var stored: GvlSnapshot?
        let repo = GvlRepository(load: { stored }, save: { stored = $0 })
        XCTAssertNil(repo.current(1000))
        repo.refresh(1000) { etag in XCTAssertNil(etag); return .fetched(body: body, etag: "v100") }
        XCTAssertEqual(repo.current(1000)?.version, 100)
        repo.refresh(2000) { etag in XCTAssertEqual(etag, "v100"); return .notModified }
        XCTAssertEqual(stored?.fetchedAt, 2000)
        repo.refresh(3000) { _ in throw GvlRepository.Failure.invalidResponse }
        XCTAssertNotNil(repo.current(2000 + 604800000))
        XCTAssertNil(repo.current(2001 + 604800000))
        XCTAssertNil(repo.current(1999))
        repo.observeLatest(102)
        XCTAssertNil(repo.current(3000))
        XCTAssertFalse(repo.acceptBundled(.init(body: body, etag: nil, fetchedAt: 4000, latestKnownVersion: 100), now: 3000))
        XCTAssertFalse(repo.acceptBundled(.init(body: body, etag: nil, fetchedAt: 3000, latestKnownVersion: 100), now: 3000))
        XCTAssertFalse(repo.acceptBundled(.init(body: body, etag: nil, fetchedAt: nil, latestKnownVersion: 100), now: 3000))
    }
}
