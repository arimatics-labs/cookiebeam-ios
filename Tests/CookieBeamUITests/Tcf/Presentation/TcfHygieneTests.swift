#if canImport(JavaScriptCore)
import XCTest
@testable import CookieBeamUI

final class TcfHygieneTests: XCTestCase {
    func testNativeTcfHasNoWebViewOrReleaseLogging() throws {
        let root = TcfFixture.root.appendingPathComponent("sdks/ios/Sources")
        for directory in ["CookieBeam/Tcf", "CookieBeamUI/Tcf"] {
            let files = try XCTUnwrap(FileManager.default.enumerator(at: root.appendingPathComponent(directory), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                for forbidden in ["WKWebView", "UIWebView", "import WebKit"] { XCTAssertFalse(text.contains(forbidden), file.lastPathComponent) }
                XCTAssertNil(text.range(of: #"\b(print|debugPrint|NSLog|os_log)\s*\("#, options: .regularExpression), file.lastPathComponent)
                XCTAssertFalse(text.contains("String(describing: error)"), "TCF errors must use redacted presentation states")
            }
        }
    }
    func testPublicTcfUiCannotOverrideIdentityStoreOrHidePolicyControls() throws {
        let directory = TcfFixture.root.appendingPathComponent("sdks/ios/Sources/CookieBeamUI/Tcf")
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            let publicLines = text.components(separatedBy: .newlines).filter { $0.contains("public ") }.joined(separator: "\n")
            for forbidden in ["cmpId", "cmpVersion", "UserDefaults", "wipeOnError", "hideReject", "hideLegitimate", "TcfAction", "TcfChoices"] {
                XCTAssertFalse(publicLines.contains(forbidden), file.lastPathComponent)
            }
        }
        let store = try String(contentsOf: TcfFixture.root.appendingPathComponent("sdks/ios/Sources/CookieBeam/Tcf/UserDefaultsInAppKeyStore.swift"), encoding: .utf8)
        // Code only: the file's doc comment says "No public initializer ...", which is the point.
        XCTAssertNil(store.range(of: #"public\s+(convenience\s+)?init\s*\("#, options: .regularExpression)); XCTAssertTrue(store.contains("defaults: .standard"))
    }
}
#endif
