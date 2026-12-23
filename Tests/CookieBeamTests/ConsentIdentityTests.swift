import Foundation
import XCTest
@testable import CookieBeam

final class ConsentIdentityTests: XCTestCase {
    private func loadFixture(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("contract/fixtures/consent-identity/\(name).json")
        return try Data(contentsOf: url)
    }

    // android: parsesAndAppliesRecordedFixtures
    func testRecordedFixtures() throws {
        guard case .ok(let apply) = ConsentIdentityParser.parseResponse(status: 200, data: try loadFixture("apply")) else {
            return XCTFail("Expected ok apply response")
        }
        let applied = try XCTUnwrap(ConsentIdentityParser.applyAnswer(current: nil, answer: apply, knownCategories: ["necessary", "analytics", "marketing"]))
        XCTAssertEqual(applied.choices, ["necessary": true, "analytics": true, "marketing": false])
        XCTAssertTrue(applied.fromSubject)
        XCTAssertEqual(applied.usOptOutChoices, ["saleSharing": false])

        guard case .ok(let restrict) = ConsentIdentityParser.parseResponse(status: 200, data: try loadFixture("restrict")) else {
            return XCTFail("Expected ok restrict response")
        }
        let restricted = try XCTUnwrap(ConsentIdentityParser.applyAnswer(
            current: IdentityLocalRecord(choices: ["necessary": true, "analytics": true, "marketing": true], fromSubject: false),
            answer: restrict,
            knownCategories: ["necessary", "analytics", "marketing"]
        ))
        XCTAssertEqual(restricted.choices["marketing"], false)
        XCTAssertTrue(restricted.gpcRespected)

        guard case .ok(let clear) = ConsentIdentityParser.parseResponse(status: 200, data: try loadFixture("clear")) else {
            return XCTFail("Expected ok clear response")
        }
        let cleared = try XCTUnwrap(ConsentIdentityParser.applyAnswer(current: applied, answer: clear, knownCategories: ["necessary", "analytics"]))
        XCTAssertTrue(cleared.choices.isEmpty)
        XCTAssertFalse(cleared.fromSubject)
        XCTAssertTrue(cleared.gpcRespected)

        guard case .ok(let unchanged) = ConsentIdentityParser.parseResponse(status: 200, data: try loadFixture("unchanged")) else {
            return XCTFail("Expected ok unchanged response")
        }
        XCTAssertEqual(ConsentIdentityParser.applyAnswer(current: applied, answer: unchanged, knownCategories: ["necessary", "analytics"]), applied)

        XCTAssertEqual(ConsentIdentityParser.parseResponse(status: 401, data: try loadFixture("error-401")), .unauthorized)
    }

    // android: aRestrictionKeepsADeviceChoiceAndNeverGivesBackAService
    func testARestrictionKeepsADeviceChoiceAndNeverGivesBackAService() throws {
        func answer(keepAsOwn: Bool) -> IdentitySyncAnswer {
            IdentitySyncAnswer(
                grant: "g", expiresAt: "2099-01-01T00:00:00.000Z", version: 1, applyCategories: nil, applyAllowedServices: [:],
                applyGpcRespected: nil, applyUsOptOutChoices: [:],
                restrict: IdentityRestrict(refusedCategories: ["marketing"], allowedServices: ["analytics": ["ga", "heap"]], keepAsOwn: keepAsOwn),
                clear: false, keep: nil, logRestore: false
            )
        }
        let own = IdentityLocalRecord(choices: ["analytics": true], fromSubject: false, allowedServices: ["analytics": ["ga"]])
        let next = try XCTUnwrap(ConsentIdentityParser.applyAnswer(current: own, answer: answer(keepAsOwn: false), knownCategories: ["analytics", "marketing"]))
        XCTAssertEqual(next.allowedServices["analytics"], ["ga"])
        XCTAssertFalse(next.fromSubject)
        XCTAssertEqual(ConsentIdentityParser.applyAnswer(current: nil, answer: answer(keepAsOwn: false), knownCategories: ["analytics"])?.fromSubject, true)
        XCTAssertEqual(ConsentIdentityParser.applyAnswer(current: nil, answer: answer(keepAsOwn: true), knownCategories: ["analytics"])?.fromSubject, false)
    }
}
