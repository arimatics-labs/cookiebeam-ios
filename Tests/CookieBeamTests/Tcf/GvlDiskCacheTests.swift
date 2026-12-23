import Foundation
import XCTest
@testable import CookieBeam
final class GvlDiskCacheTests: XCTestCase {
    // android: cacheIsAtomicScopedAndRejectsTraversal
    func testCacheIsAtomicScopedAndRejectsTraversal() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = try GvlDiskCache(directory: directory, scope: "scope-a")
        let snapshot = GvlSnapshot(body: "{}", etag: "tag", fetchedAt: 1000, latestKnownVersion: 100)
        try cache.save(snapshot)
        XCTAssertEqual(try GvlDiskCache(directory: directory, scope: "scope-a").load(), snapshot)
        XCTAssertNil(try GvlDiskCache(directory: directory, scope: "scope-b").load())
        XCTAssertThrowsError(try GvlDiskCache(directory: directory, scope: "../escape"))
    }
}
