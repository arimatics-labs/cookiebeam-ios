import XCTest
@testable import CookieBeam
final class TcfDerivedCategoriesTests: XCTestCase {
    // android: onlyConsentPurposesDeriveCategories
    func testOnlyConsentPurposesDeriveCategories() {
        XCTAssertEqual(TcfDerivedCategories.granted([]), ["necessary"])
        XCTAssertEqual(TcfDerivedCategories.granted([1,7,8,9,10]), ["necessary", "analytics"])
        XCTAssertEqual(TcfDerivedCategories.granted([7], mapping: ["marketing": [7], "analytics": []]), ["necessary", "marketing"])
        XCTAssertEqual(TcfDerivedCategories.granted([], mapping: ["marketing": [7]]), ["necessary"])
    }
}
