import Foundation
import XCTest
@testable import CookieBeam
final class TcfHygieneTests: XCTestCase {
    // android: tcfSourcesHaveNoBrowserLoggingOrIdentityOptions
    func testTcfSourcesHaveNoBrowserLoggingOrIdentityOptions() throws {
        let root = Fixtures.sdksDirectory.appendingPathComponent("ios/Sources/CookieBeam/Tcf")
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            XCTAssertNil(source.range(of: #"\b(WKWebView|UIWebView|NSLog|print|debugPrint|os_log)\s*\("#, options: .regularExpression), file.lastPathComponent)
        }
        let source = try String(contentsOf: root.appendingPathComponent("TcfSession.swift"), encoding: .utf8)
        let options = source.components(separatedBy: "public struct TcData")[0]
        XCTAssertNil(options.range(of: "cmpId|store|wipe|hideReject|hideLI", options: [.regularExpression, .caseInsensitive]))
    }
}
