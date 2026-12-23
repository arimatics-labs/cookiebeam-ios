import Foundation
import XCTest
@testable import CookieBeam
final class TcfDisplayLanguageTests: XCTestCase {
    final class RecordingCodec: TcfCodec {
        let base = TcfLifecycleTests.Codec()
        var language: String?
        func encode(_ input: TcfEncodingInput) throws -> TcfDecoded { language = input.language; return try base.encode(input) }
        func decode(_ value: String) throws -> TcfDecoded { try base.decode(value) }
        func keys(_ value: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] { try base.keys(value, config: config, gvl: gvl, tv: tv, ac: ac) }
    }
    // android: encoderUsesDisplayedLanguageIncludingEnglishFallback
    func testEncoderUsesDisplayedLanguageIncludingEnglishFallback() async throws {
        for (returned, expected) in [("de", "de"), ("en", "en"), ("bad-language", "en")] {
            let codec = RecordingCodec(); let f = try PresentationFixture(codec: codec)
            f.api.gvlBody = Fixtures.edit(f.api.gvlBody, ["language": returned])
            await f.binding.refresh()
            let snapshot = try XCTUnwrap(f.binding.presentationSnapshot())
            let record = try f.binding.act(.rejectAll, screen: 2, language: "zz", expectedRevision: snapshot.revision)
            XCTAssertEqual(record.consentLanguage, expected)
            XCTAssertEqual(codec.language, expected)
        }
    }
}
