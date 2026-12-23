import XCTest
@testable import CookieBeam
final class TcfConfigParsingTests: XCTestCase {
    // android: primitiveTypesAreNotCoerced
    func testPrimitiveTypesAreNotCoerced() {
        let raw = Fixtures.read("tcf/configs/validation-staging.json")
        for value in ["true", #""1""#, "1.5"] {
            XCTAssertNil(TcfConfig.parse(Fixtures.edit(raw, ["settingsVersion": Fixtures.json(value)])))
        }
    }

    // android: unknownVersionAndCountryFailClosed
    func testUnknownVersionAndCountryFailClosed() {
        XCTAssertNil(TcfConfig.parse(#"{"settingsVersion":2}"#))
        XCTAssertNil(TcfConfig.parse(#"{"settingsVersion":1,"enabled":true,"publisherCountryCode":"XK"}"#))
        let config = TcfConfig.parse(Fixtures.read("tcf/configs/validation-staging.json"))
        XCTAssertEqual(config?.publisherCountryCode, "DE")
        XCTAssertTrue(config?.restrictions.isEmpty == true)
    }
}
