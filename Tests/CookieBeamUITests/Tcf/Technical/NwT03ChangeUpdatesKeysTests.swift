#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import XCTest
@testable import CookieBeam
final class NwT03ChangeUpdatesKeysTests: TcfPlatformTest {
    private final class Observer: NSObject {
        var snapshots: [[String: Any]] = []
        override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
            snapshots.append(UserDefaults.standard.dictionaryRepresentation().filter { $0.key.hasPrefix("IABTCF_") })
        }
    }
    func testTcKeyObserverSeesTheCompleteNewSnapshot() throws {
        _ = try launch()
        let observer = Observer(); let defaults = UserDefaults.standard
        defaults.addObserver(observer, forKeyPath: "IABTCF_TCString", options: .new, context: nil)
        defer { defaults.removeObserver(observer, forKeyPath: "IABTCF_TCString") }
        for action in [TcfAction.acceptAll, .rejectAll, .save(.init(purposeConsents: [1], vendorConsents: [1], disclosedVendors: [1,2,3,5]), atpConsents: [])] {
            let count = observer.snapshots.count
            let record = try act(action, screen: 2)
            XCTAssertGreaterThan(observer.snapshots.count, count)
            let snapshot = try XCTUnwrap(observer.snapshots.last)
            XCTAssertEqual(snapshot["IABTCF_TCString"] as? String, record.tcString)
            let expected = try codec.keys(codec.decode(record.tcString), config: TcfFixture.config(), gvl: TcfFixture.gvl(), tv: false, ac: nil)
            for (key, value) in expected {
                switch value { case let .integer(number): XCTAssertEqual(snapshot[key] as? Int, number)
                case let .text(text): XCTAssertEqual(snapshot[key] as? String, text) }
            }
        }
    }
}
#endif
