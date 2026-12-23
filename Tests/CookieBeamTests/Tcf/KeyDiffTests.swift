import XCTest
@testable import CookieBeam
final class KeyDiffTests: XCTestCase {
    // android: everyReferenceKeyHasExactTypeAndPlatform
    func testEveryReferenceKeyHasExactTypeAndPlatform() throws {
        let table = Fixtures.json(Fixtures.read("tcf/iabtcf-keys.v1.json")) as! [String: Any]
        for r in table["keys"] as! [[String: Any]] {
            let key = (r["key"] as! String).replacingOccurrences(of: "{ID}", with: "7")
            let integer = r["type"] as? String == "int"
            let correct: TcfValue = integer ? .integer(1) : .text("value")
            let wrong: TcfValue = integer ? .text("1") : .integer(1)
            if r["absent"] as? Bool == true {
                XCTAssertThrowsError(try KeyWritePlan.make([], [key: correct], tv: true), key)
            } else {
                XCTAssertEqual(try KeyWritePlan.make([], [key: correct], tv: true).set.first?.1, correct, key)
                XCTAssertThrowsError(try KeyWritePlan.make([], [key: wrong], tv: true), key)
                if r["platforms"] as? String == "ctv" { XCTAssertThrowsError(try KeyWritePlan.make([], [key: correct]), key) }
            }
        }
    }
    // android: invalidPublicKeyTypesAreRejected
    func testInvalidPublicKeyTypesAreRejected() {
        XCTAssertThrowsError(try KeyWritePlan.make([], ["IABTCF_CmpSdkID": .text("2")]))
        XCTAssertThrowsError(try KeyWritePlan.make([], ["unrelated": .integer(2)]))
    }

    // android: diffIsOrderedAndUnreadableIsUntouched
    func testDiffIsOrderedAndUnreadableIsUntouched() throws {
        let next: [String: TcfValue] = ["IABTCF_TCString": .text("new"), "IABTCF_CmpSdkID": .integer(2)]
        let plan = try KeyWritePlan.make(["IABTCF_PublisherRestrictions7", "IABTCF_TCString"], next)
        XCTAssertEqual(plan.remove, ["IABTCF_PublisherRestrictions7"])
        XCTAssertEqual(plan.set.last?.0, "IABTCF_TCString")
        XCTAssertTrue(try KeyWritePlan.make([], next, readable: false).set.isEmpty)
        XCTAssertTrue(try KeyWritePlan.make([], next, readable: false).remove.isEmpty)
        XCTAssertEqual(try KeyWritePlan.make([], next, publicKeys: ["IABTCF_AddtlConsent", "unrelated"], foreign: true).remove, ["IABTCF_AddtlConsent"])
    }
}
