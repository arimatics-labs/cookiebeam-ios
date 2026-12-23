import Foundation
import XCTest
@testable import CookieBeam
final class TcfLifecycleCorpusTests: XCTestCase {
    // android: lifecycleCorpus
    func testLifecycleCorpus() throws {
        let cases = Fixtures.json(Fixtures.read("tcf/lifecycle-cases.json")) as! [[String: Any]]
        for c in cases {
            let id = c["id"] as! String
            let now = (c["now"] as! NSNumber).int64Value
            let original = Fixtures.json(Fixtures.read("tcf/configs/validation-staging.json")) as! [String: Any]
            let config = TcfConfig.parse(Fixtures.read("tcf/configs/validation-staging.json"))!
            let gvl = try Gvl.parse(Fixtures.read("tcf/gvl/synthetic-v100.json"))
            let store = TcfLifecycleTests.Store(); store.keys["app_unrelated"] = .text("keep")
            let first = TcfLifecycle(store, codec: TcfLifecycleTests.Codec(), identity: { 4095 })
            _ = first.refresh(config, gvl, now: now, fetchedAt: now, latest: 100)
            _ = try first.act(.acceptAll, now: now, screen: 1, language: "en")
            let before = store.keys
            if c["corrupt"] as? Bool == true { store.privateValue = "{broken" }
            if let changes = c["journal"] as? [String: Any] {
                let journal = (Fixtures.json(store.privateValue!) as! [String: Any]).merging(changes) { _, new in new }
                store.privateValue = String(decoding: try JSONSerialization.data(withJSONObject: journal), as: UTF8.self)
            }
            store.unreadable = c["unreadable"] as? Bool == true
            let next = original.merging(c["config"] as? [String: Any] ?? [:]) { _, new in new }
            let nextConfig = TcfConfig.parse(String(decoding: try JSONSerialization.data(withJSONObject: next), as: UTF8.self))!
            let nextGvl = try (c["gvl"] as? String).map { try Gvl.parse(Fixtures.read("tcf/" + $0)) } ?? gvl
            let offline = c["offline"] as? Bool == true
            let age = (c["age"] as? NSNumber)?.int64Value ?? 0
            let restored = TcfLifecycle(store, codec: TcfLifecycleTests.Codec(), identity: { c["cmpId"] as? Int ?? 4095 })
            let result = restored.refresh(nextConfig, offline ? nil : nextGvl, now: now + age, fetchedAt: offline ? nil : now, latest: 100)
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(result.status.rawValue, expect["status"] as? String, id)
            XCTAssertEqual(result.reason, expect["reason"] as? String, id)
            if !store.unreadable { XCTAssertEqual(restored.record != nil, expect["record"] as? Bool, id) }
            XCTAssertEqual(store.keys["IABTCF_TCString"] != nil, expect["public"] as? Bool, id)
            XCTAssertEqual(store.keys["app_unrelated"], .text("keep"), id)
            if c["sameKeys"] as? Bool == true { XCTAssertEqual(store.keys, before, id) }
        }
    }
}
