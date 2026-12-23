import Foundation
import XCTest

/// Instrumented parity on an iPhone or Apple TV simulator: the real sample app, the real native
/// layers, the production engine and the real `UserDefaults.standard`/Keychain adapter. Inputs are
/// the bundled corpus fixtures with the corpus clock (sample parity mode), so every stored
/// IABTCF_*/IABGPP_* key must equal the shared conformance corpus (`ParityCorpus`).
///
/// iOS taps; tvOS uses only the Siri Remote (D-pad focus moves and Select), never taps.
final class TcfDeviceParityTests: XCTestCase {
    private static let cmpIdentity = 526
    #if os(tvOS)
    private static let tv = true
    #else
    private static let tv = false
    #endif
    private var app: XCUIApplication!
    private var corpus: ParityCorpus!

    override func setUpWithError() throws {
        continueAfterFailure = false
        #if os(tvOS)
        // TCF is switched off on Apple TV until IAB lists CMP 526 for CTV (CmpIdentity.CTV_REGISTERED, #4659):
        // there is no TCF flow to drive. Remove this when CTV_REGISTERED flips.
        throw XCTSkip("Apple TV TCF is dormant until IAB lists CMP 526 for CTV (#4659)")
        #endif
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cases", withExtension: "json"),
                                "sdks/contract/fixtures/tcf/cases.json must be bundled into the test runner")
        corpus = try ParityCorpus(data: Data(contentsOf: url))
    }

    override func tearDown() {
        app?.terminate()
        super.tearDown()
    }

    // MARK: Flows

    func testFirstLayerAcceptAllStoresCorpusKeys() throws {
        let expected = try corpusRow("accept-all")
        try launch(now: expected.now, reset: true)
        requireFirstLayer()
        activate("tcf-accept")
        try assertStoredKeys(expected)
        XCTAssertTrue(app.staticTexts["vendor-running"].waitForExistence(timeout: 5), "Purpose 1 + vendor 1 consent must start the stand-in")
    }

    func testFirstLayerRejectAllStoresCorpusKeys() throws {
        let expected = try corpusRow("reject-mixed-li")
        try launch(now: expected.now, reset: true)
        requireFirstLayer()
        activate("tcf-reject")
        try assertStoredKeys(expected)
        XCTAssertTrue(app.staticTexts["vendor-stopped"].waitForExistence(timeout: 5))
    }

    /// Reopen from settings, close without a change, relaunch: the stored keys stay those of the
    /// corpus `reopen-no-change` row and no first layer is shown again.
    func testReopenWithoutChangeAndRelaunchKeepTheStoredDecision() throws {
        let expected = try corpusRow("reopen-no-change")
        try launch(now: expected.now, reset: true)
        requireFirstLayer()
        activate("tcf-accept")
        try assertStoredKeys(expected)

        activate("privacy-choices")
        XCTAssertTrue(app.otherElements["tcf-secondary"].waitForExistence(timeout: 10), "Reopen must show the secondary layer")
        XCTAssertTrue(app.buttons["tcf-withdraw"].exists, "Withdrawal must be reachable from the reopened layer")
        close()
        XCTAssertTrue(waitForAbsence(app.otherElements["tcf-secondary"]), "Closing without a change must dismiss the layer")
        try assertStoredKeys(expected)

        app.terminate()
        try launch(now: expected.now, reset: false)
        XCTAssertFalse(app.otherElements["tcf-initial"].waitForExistence(timeout: 5), "A current decision must not resurface")
        try assertStoredKeys(expected)
    }

    #if os(tvOS)
    /// TV focus rules: neutral initial focus (never on a consent action), Menu is never a choice.
    func testTvInitialFocusIsNeutralAndMenuIsNeverAChoice() throws {
        let expected = try corpusRow("accept-all")
        try launch(now: expected.now, reset: true)
        requireFirstLayer()
        XCTAssertFalse(app.buttons["tcf-accept"].hasFocus, "Initial focus must not rest on Accept all")
        XCTAssertFalse(app.buttons["tcf-reject"].hasFocus, "Initial focus must not rest on Reject all")
        XCUIRemote.shared.press(.menu)
        app.activate()
        XCTAssertTrue(app.otherElements["tcf-initial"].waitForExistence(timeout: 5), "Menu must not dismiss the first layer")
        activate("tcf-accept")
        try assertStoredKeys(expected)
    }
    #endif

    // MARK: Helpers

    private func corpusRow(_ id: String) throws -> ParityCorpus.Expectation {
        try corpus.expectation(id, identity: Self.cmpIdentity, tv: Self.tv)
    }

    private func launch(now: Int64, reset: Bool) throws {
        app = XCUIApplication()
        app.launchEnvironment = ["COOKIEBEAM_TCF_FIXTURE": "1", "COOKIEBEAM_TCF_VALIDATION": "1",
                                 "COOKIEBEAM_TCF_NOW": String(now), "COOKIEBEAM_TCF_LANGUAGE": "en"]
        if reset { app.launchEnvironment["COOKIEBEAM_TCF_RESET"] = "1" }
        app.launch()
    }

    private func requireFirstLayer() {
        XCTAssertTrue(app.otherElements["tcf-initial"].waitForExistence(timeout: 30),
                      "The first layer must appear (\(sdkState()), presentation-unavailable: \(app.staticTexts["presentation-unavailable"].exists))")
        XCTAssertEqual(app.staticTexts["tcf-validation-identity"].label, "526", "Sample must run with the registered CMP ID (#6316)")
        for id in ["tcf-accept", "tcf-reject", "tcf-manage"] { XCTAssertTrue(app.buttons[id].exists, id) }
    }

    private func activate(_ id: String) {
        let element = app.buttons[id]
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing button \(id)")
        #if os(tvOS)
        focus(element, id)
        XCUIRemote.shared.press(.select)
        #else
        element.tap()
        #endif
    }

    private func close() {
        #if os(tvOS)
        let close = app.buttons["tcf-close"]
        if close.exists { focus(close, "tcf-close"); XCUIRemote.shared.press(.select) } else { XCUIRemote.shared.press(.menu) }
        #else
        app.buttons["tcf-close"].tap()
        #endif
    }

    #if os(tvOS)
    /// D-pad walk: down through the layer first, then up (toolbar), at most 40 presses each way.
    private func focus(_ element: XCUIElement, _ id: String) {
        // In a List (the sample's settings), tvOS gives focus to the row cell that holds the
        // button, not to the button itself; select on that row activates the button. The caller's
        // next assertion (the layer that opens) still proves the press reached the control.
        let row = app.cells.containing(.button, identifier: id).firstMatch
        // The hidden first layer and the open layer can both carry a control with this id (e.g. two
        // "tcf-close" buttons). `element` resolves to one of them, so also accept focus on any
        // element with the id; the press then lands on the focused one (run 41787540045 failed
        // with tcf-close focused but `element` pointing at the other button).
        let anyWithId = app.descendants(matching: .any).matching(identifier: id)
            .element(matching: NSPredicate(format: "hasFocus == true"))
        func isFocused() -> Bool { element.hasFocus || anyWithId.exists || (row.exists && row.hasFocus) }
        for direction in [XCUIRemote.Button.down, .up] {
            for _ in 0..<40 {
                if isFocused() { return }
                XCUIRemote.shared.press(direction)
                // The press is asynchronous; let the focus engine settle before the next check
                // (run 41788302170 failed while tcf-close was already focused).
                Thread.sleep(forTimeInterval: 0.3)
            }
        }
        if isFocused() { return }
        let current = app.descendants(matching: .any).element(matching: NSPredicate(format: "hasFocus == true"))
        XCTFail("D-pad navigation could not focus \(id); focused now: \(current.exists ? current.debugDescription : "nothing")")
    }
    #endif

    private func storedKeys() throws -> [String: Any] {
        let dump = app.staticTexts["tcf-stored-keys"]
        guard dump.waitForExistence(timeout: 10) else { XCTFail("Key dump tcf-stored-keys not found"); return [:] }
        let text = dump.label.isEmpty ? (dump.value as? String ?? "") : dump.label
        return try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] ?? [:]
    }

    /// Polls the in-app dump until it matches (writes complete before the layer closes).
    private func assertStoredKeys(_ expected: ParityCorpus.Expectation, file: StaticString = #filePath, line: UInt = #line) throws {
        // tcf-error means the action reached the SDK and its commit failed while the layer stayed open
        // (e.g. no CMP identity in the bundled engine, run 41703605059); without it, the press most
        // likely never reached the button.
        XCTAssertTrue(waitForAbsence(app.otherElements["tcf-initial"]),
                      "The first layer must close after the action (tcf-error shown: \(app.staticTexts["tcf-error"].exists), \(sdkState()))",
                      file: file, line: line)
        // A failed commit also closes the layer: the SDK turns notReady and drops the session
        // (run 41743412627 on tvOS). Name that failure instead of reporting only absent keys.
        XCTAssertFalse(app.staticTexts["presentation-unavailable"].exists,
                       "The action closed the layer but the commit failed (\(sdkState()))", file: file, line: line)
        var problems = ["no key dump"]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            problems = ParityCorpus.mismatches(device: try storedKeys(), expected: expected)
            if problems.isEmpty { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTFail("Stored keys differ from the corpus:\n" + problems.joined(separator: "\n"), file: file, line: line)
    }

    /// Parity-only SDK status and last presentation error from the sample (`tcf-status`).
    private func sdkState() -> String {
        let state = app.staticTexts["tcf-status"]
        return state.exists ? state.label : "tcf-status not found"
    }

    private func waitForAbsence(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        return XCTWaiter.wait(for: [gone], timeout: timeout) == .completed
    }
}

/// Pure corpus checks, run in the same runner so a broken expectation is never mistaken for a device bug.
final class ParityCorpusTests: XCTestCase {
    func testIdentitySubstitutionReproducesTheValidationRow() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "cases", withExtension: "json"))
        let corpus = try ParityCorpus(data: Data(contentsOf: url))
        func strings(_ e: ParityCorpus.Expectation) -> [String: String] { e.set.mapValues { "\($0)" } }
        XCTAssertEqual(ParityCorpus.cmpIdField(4094), "_-")
        XCTAssertEqual(strings(try corpus.expectation("accept-all", identity: 4094)),
                       strings(try corpus.expectation("validation-identity", identity: 4094)))
        XCTAssertEqual(strings(try corpus.expectation("accept-all", identity: 4094, tv: true)),
                       strings(try corpus.expectation("tv-dual", identity: 4094, tv: true)))
    }
}
