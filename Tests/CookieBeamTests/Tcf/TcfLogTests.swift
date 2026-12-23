import Foundation
import XCTest
@testable import CookieBeam

final class TcfLogTests: XCTestCase {
    // android: pendingLogRetainsTcfAndOldLogsRemainReadable
    func testPendingLogRetainsTcfAndOldLogsRemainReadable() throws {
        let old = ConsentLogRequest(bannerId: "banner", consentChoices: ["necessary": true], platform: "ios", sdkVersion: "1")
        let oldBody = try JSONEncoder().encode(old)
        XCTAssertNil((try JSONSerialization.jsonObject(with: oldBody) as? [String: Any])?["tcf"])
        XCTAssertNil(try JSONDecoder().decode(ConsentLogRequest.self, from: oldBody).tcf)
        let request = ConsentLogRequest(bannerId: "banner", consentChoices: ["necessary": true], platform: "ios", sdkVersion: "1", tcf: TcfLogPayload(tcString: "encoded-choice", addtlConsent: "2~1.2", environment: "staging"))
        let pending = try JSONEncoder().encode(request)
        XCTAssertEqual(request, try JSONDecoder().decode(ConsentLogRequest.self, from: pending))
        let object = try JSONSerialization.jsonObject(with: pending) as? [String: Any]
        XCTAssertEqual(try JSONDecoder().decode(ConsentLogRequest.self, from: pending).tcf?.environment, "staging")
        XCTAssertEqual((object?["tcf"] as? [String: String])?["tcString"], "encoded-choice")
    }
}
