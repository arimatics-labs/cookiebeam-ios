import XCTest
@testable import CookieBeamUI
final class TcfAppearanceTests: XCTestCase {
    func testResolvedContrastAndInvalidPaletteFallback() {
        XCTAssertEqual(TcfPalette.standard.contrast, 21, accuracy: 0.0001)
        let gray = TcfRGB(red: 0.5, green: 0.5, blue: 0.5)
        let bad = TcfPalette(foreground: gray, background: gray)
        XCTAssertGreaterThanOrEqual(bad.compliant.contrast, 5)
        XCTAssertEqual(bad.compliant.foreground, TcfPalette.standard.foreground)
        let invalid = TcfPalette(foreground: .init(red: .nan, green: 0, blue: 0), background: gray)
        XCTAssertGreaterThanOrEqual(invalid.compliant.contrast, 5)
    }
}
