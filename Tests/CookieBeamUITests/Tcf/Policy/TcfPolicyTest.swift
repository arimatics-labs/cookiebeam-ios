#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@MainActor
class TcfPolicyTest: XCTestCase {
    let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchEnvironment["COOKIEBEAM_TCF_VALIDATION"] = "1"
        app.launchEnvironment["COOKIEBEAM_TCF_RESET"] = "1"
        app.launchEnvironment["COOKIEBEAM_BANNER_ID"] = "2a7ccf5b-eecd-457d-b09e-684195483e6b"
        // Live (COOKIEBEAM_TCF_SUBMISSION=0, what scripts/evidence.sh sets for the evidence): the
        // validation banner's published production environment, fetched from the server. Offline
        // (default, for diagnosis without the server): the committed IAB GVL v186 and nine vendors,
        // served by the sample itself.
        app.launchEnvironment["COOKIEBEAM_ENV"] = Self.submission ? "staging" : "production"
        app.launchEnvironment["COOKIEBEAM_TCF_SUBMISSION"] = Self.submission ? "1" : "0"
        app.launchEnvironment["COOKIEBEAM_TCF_LANGUAGE"] = app.launchEnvironment["COOKIEBEAM_TCF_LANGUAGE"] ?? ProcessInfo.processInfo.environment["COOKIEBEAM_TCF_LANGUAGE"] ?? "en"
        if !Self.submission { try Self.waitForSimulatorNetwork() }
        app.launch()
        XCTAssertTrue(app.otherElements["tcf-initial"].waitForExistence(timeout: 30), "Real validation presentation required; no fixture UI substitutes. Screen: \(app.debugDescription.prefix(4000))")
        XCTAssertTrue(app.staticTexts["tcf-validation-identity"].label == "526", "Evidence must use the registered CMP ID 526 (#6316)")
    }
    /// Live runs only. On the hosted Macs the simulator can have no network at all for a while: in
    /// run 47361557233 the app's requests to four hosts (ours, Cloudflare, Apple) all timed out while
    /// the Mac itself got an answer in half a second. This test process runs in the same simulator,
    /// so it waits here until a request gets through, and says how long that took.
    private static var networkSeen = false
    static func waitForSimulatorNetwork() throws {
        if networkSeen { return }
        let started = Date()
        var attempts: [String] = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: configuration)
        while Date().timeIntervalSince(started) < 150 {
            // github.com is the control: unlike ours it advertises no HTTP/3, so "ours fails, control
            // answers" points at the route to our edge and "both fail" at the simulator.
            let done = DispatchSemaphore(value: 0)
            let result = NetworkAttempt(), control = NetworkAttempt()
            for (url, into) in [("https://cookiebeam.com/api/health", result), ("https://github.com/robots.txt", control)] {
                session.dataTask(with: URL(string: url)!) { _, response, error in
                    into.text = (response as? HTTPURLResponse).map { "http \($0.statusCode)" } ?? "error \((error as NSError?)?.code ?? 0)"
                    done.signal()
                }.resume()
            }
            _ = done.wait(timeout: .now() + 10); _ = done.wait(timeout: .now() + 2)
            attempts.append("\(Int(Date().timeIntervalSince(started)))s: \(result.text) (control \(control.text))")
            if result.text.hasPrefix("http ") {
                networkSeen = true
                print("Simulator network ready: \(attempts.joined(separator: ", "))")
                return
            }
            Thread.sleep(forTimeInterval: 2)
        }
        XCTFail("The simulator had no network for 150 s; no live test can run. Attempts: \(attempts.joined(separator: ", "))")
        throw CocoaError(.featureUnsupported)
    }
    private final class NetworkAttempt: @unchecked Sendable { var text = "no answer" }
    static var submission: Bool { ProcessInfo.processInfo.environment["COOKIEBEAM_TCF_SUBMISSION"] != "0" }
    /// The first vendor row of the legitimate-interest page, read from the page itself (call after
    /// `openLi()`). Offline that is Quantcast (11), as in the Android evidence. On the real list the
    /// row "tcf-object-vendor-11" was never in the tree in three runs with three ways of scrolling
    /// (last: 47399628791, which passed it and ended at vendor 706), so the tests no longer assume
    /// an id; every step prints what the tree holds, so the log shows which vendor came first.
    var liVendor: Int { 11 }
    func firstLiVendor() -> Int {
        if Self.submission { return liVendor }
        let deadline = Date().addingTimeInterval(120)
        var drags = 0
        while Date() < deadline {
            let ids = identifiers()
            print("LI page after \(drags) drags: \(Self.ends(ids))")
            if let id = ids.lazy.compactMap({ $0.hasPrefix(Self.vendorRow) ? Int($0.dropFirst(Self.vendorRow.count)) : nil }).first {
                print("First legitimate-interest vendor row: \(id)")
                return id
            }
            drag(); drags += 1
        }
        capture("missing-li-vendor-row")
        XCTFail("No legitimate-interest vendor row after \(drags) drags. In the tree: \(onScreenIdentifiers())")
        return liVendor
    }
    private static let vendorRow = ["tcf", "object", "vendor", ""].joined(separator: "-")
    private static func ends(_ ids: [String]) -> String {
        ids.count <= 8 ? ids.joined(separator: " ") : (ids.prefix(4) + ["…"] + ids.suffix(4)).joined(separator: " ")
    }
    /// A press-and-drag, not a swipe: 0.4 of a screen under the finger. It still carries the list
    /// further (about a screen per drag in run 47399628791).
    private func drag(back: Bool = false) {
        // Starts at mid-screen: at the largest text size the fixed action bar covers the lower part of
        // the screen, and a drag that starts on it scrolls nothing (suspected in run 47409063986, where
        // the large-text test never moved; not yet confirmed on a Mac).
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: back ? 0.3 : 0.5))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: back ? 0.5 : 0.15))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
    }
    /// Only the large-text test sets this: the policy tests reach their elements with slow drags at
    /// the default text size (33 of 33 scroll paths in run 49355999816), and stay as they were.
    var flingWhenFar = false
    /// Set by a test whose element sits at the end of the page: the window's frame includes the fixed
    /// action bar, which clips the scroll view, so an element can be "inside the window" and still
    /// hidden below the bar (run 49496669274: NW-P16 passed and its capture showed no other vendors).
    var clearOfActionBar = false
    func visible(_ id: String) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        // Stops on a time budget and leaves a screenshot and the trail of the scroll: an earlier
        // loop died at the test allowance with nothing to read.
        let deadline = Date().addingTimeInterval(150)
        var trail: [String] = [], drags = 0
        while Date() < deadline {
            // SwiftUI rows (toggles, navigation links) can report isHittable false while fully on
            // screen, so an element also counts once its whole frame is inside the window.
            // Frames first: hit-testing a row that exists off screen preceded the iPad freeze.
            if element.exists {
                var window = app.windows.firstMatch.frame
                let frame = element.frame
                let bar = app.descendants(matching: .any).matching(identifier: "tcf-save").firstMatch
                if clearOfActionBar, bar.exists, bar.frame.minY > window.minY {
                    window = CGRect(x: window.minX, y: window.minY, width: window.width, height: bar.frame.minY - window.minY)
                }
                if window.contains(frame) || (!clearOfActionBar && window.intersects(frame) && element.isHittable) { return element }
            }
            let seen = "\(drags) (y \(element.exists ? Int(element.frame.minY) : -1)): " + Self.ends(identifiers())
            print("Looking for \(id), after drag \(seen)"); trail.append(seen)
            // Far away (the page is about 40 screens long at the largest text size with the full
            // vendor list, and a slow drag moves a third of a screen: run 49355999816 ran out of time
            // 26,000 points short of `tcf-li-link`): fling towards it, and drag slowly once it is near.
            let window = app.windows.firstMatch.frame
            let distance = element.exists ? element.frame.midY - window.midY : 0
            if flingWhenFar, abs(distance) > 4 * window.height {
                if distance > 0 { app.swipeUp(velocity: .fast) } else { app.swipeDown(velocity: .fast) }
            } else {
                // A drag can carry the row past the top of the window; come back in smaller steps.
                drag(back: element.exists && distance < 0)
            }
            drags += 1
        }
        let frame = element.exists ? "\(element.frame)" : "not in the tree"
        capture("missing-" + id)
        XCTFail("Missing visible policy element: \(id) after \(drags) drags (element: \(frame)). "
            + "Trail: \(trail.suffix(12).joined(separator: " | ")). In the tree now: \(onScreenIdentifiers())")
        return element
    }
    /// The `tcf-` identifiers in the accessibility tree, from one snapshot (a per-element query can
    /// time out on a busy iPad tree and hide the real failure).
    func onScreenIdentifiers() -> String { identifiers().prefix(120).joined(separator: " ") }
    func identifiers() -> [String] {
        let tree = app.debugDescription
        guard let pattern = try? NSRegularExpression(pattern: "identifier: '(tcf-[^']*)'") else { return [] }
        var found: [String] = []
        for match in pattern.matches(in: tree, options: [], range: NSRange(tree.startIndex..., in: tree)) {
            if let range = Range(match.range(at: 1), in: tree) { found.append(String(tree[range])) }
        }
        return found
    }
    /// A tap on the row centre lands on the label, which doesn't flip a SwiftUI Toggle.
    /// On iOS 17+ the SwiftUI Toggle exposes its switch as an inner element; at large text sizes the
    /// row wraps, so a fixed offset can miss it. Fall back to the trailing edge only without one.
    func flip(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        if inner.exists { inner.tap() } else { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
    }
    func openSecondary() { app.buttons["tcf-manage"].tap(); XCTAssertTrue(app.otherElements["tcf-secondary"].waitForExistence(timeout: 5)) }
    func openLi() { visible("tcf-li-link").tap(); XCTAssertTrue(app.otherElements["tcf-li"].waitForExistence(timeout: 5)) }
    func capture(_ check: String, suffix: String = "") {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = check + suffix; attachment.lifetime = .keepAlways
        add(attachment)
    }
    func requireText(_ id: String, contains text: String) {
        let label = visible(id).label
        XCTAssertTrue(label.localizedCaseInsensitiveContains(text), "\(id) reads \"\(label)\"; expected it to contain \"\(text)\"")
    }
}
#endif
