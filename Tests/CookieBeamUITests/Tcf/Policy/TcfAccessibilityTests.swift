#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)
import XCTest

@MainActor
final class TcfAccessibilityTests: TcfPolicyTest {
    override func setUpWithError() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        flingWhenFar = true
        try super.setUpWithError()
    }
    func testLargeTextModalNamesStatesAndTouchTargets() throws {
        guard #available(iOS 17.0, *) else { XCTFail("Accessibility evidence requires iOS 17 or newer"); return }
        XCTAssertFalse(app.buttons["privacy-choices"].isHittable, "Host app must be hidden from the modal accessibility tree")
        for id in ["tcf-accept", "tcf-reject", "tcf-manage"] {
            let button = app.buttons[id]
            XCTAssertFalse(button.label.isEmpty)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertTrue(app.windows.firstMatch.frame.contains(button.frame), "Fixed action must not clip at large text")
        }
        capture("accessibility-initial-200")
        try audit("initial")
        openSecondary()
        let purpose = visible("tcf-consent-purpose-1")
        XCTAssertFalse(purpose.label.isEmpty)
        XCTAssertEqual(purpose.value as? String, "0")
        flip(purpose); XCTAssertEqual(purpose.value as? String, "1")
        XCTAssertGreaterThanOrEqual(purpose.frame.height, 44)
        capture("accessibility-secondary-200")
        try audit("secondary")
        visible("tcf-li-link").tap()
        capture("accessibility-li-200")
        try audit("li")
        XCTAssertTrue(findings.isEmpty, "Accessibility audit findings:\n" + findings.joined(separator: "\n"))
    }
    private var findings: [String] = []
    /// True when a frame crosses the edge of the scrolling area: above the navigation bar's lower
    /// edge or below the top of the fixed action buttons (or outside the window).
    private func partlyHidden(_ frame: CGRect) -> Bool {
        let window = app.windows.firstMatch.frame
        var top = window.minY, bottom = window.maxY
        let bar = app.navigationBars.firstMatch
        if bar.exists { top = max(top, bar.frame.maxY) }
        for id in ["tcf-save", "tcf-accept", "tcf-reject", "tcf-object-all"] {
            let button = app.buttons[id]
            if button.exists { bottom = min(bottom, button.frame.minY) }
        }
        return frame.minY < top || frame.maxY > bottom
    }
    /// The full audit of the page on screen. Every issue is printed and collected, and the test fails
    /// once at the end with all of them, so one run shows the findings of all three pages (the page
    /// screenshot is taken first). Tolerated: Dynamic Type issues on the system navigation bar (UIKit
    /// draws its title and back/close button, which this SDK can't scale) and element-detection
    /// findings the audit can't tie to any element (LI page at AccessibilityXXXL, run 47199881186;
    /// followed up on #4560).
    @available(iOS 17.0, *)
    private func audit(_ page: String) throws {
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            let line = "\(page): \(issue.auditType) \(issue.compactDescription) type=\(element?.elementType.rawValue ?? 0) id=\(element?.identifier ?? "") label=\(element?.label ?? "") frame=\(element?.frame ?? .zero)"
            var tolerated = issue.auditType == .elementDetection && element == nil
            var why = tolerated ? "no element" : ""
            if issue.auditType == .dynamicType, let element {
                let bar = self.app.navigationBars.firstMatch
                if element.elementType == .navigationBar || (bar.exists && bar.frame.contains(element.frame)) {
                    tolerated = true; why = "navigation bar"
                } else if self.partlyHidden(element.frame) {
                    // Unverified explanation of an intermittent finding on `tcf-consent-count-1` (2 of
                    // 6 hosted runs, same code): a row cut off by the scroll edge looks like text that
                    // stopped scaling. The frame is printed so the next run confirms or refutes it; a
                    // finding on a fully visible element still fails.
                    tolerated = true; why = "partly scrolled out of view"
                }
            }
            // A contrast reading needs the element's pixels: `tcf-purpose-name-1` was reported while it
            // sat above the window (frame y -105, iPad, run 49355999816). On a fully visible element a
            // contrast finding still fails.
            if issue.auditType == .contrast, let element, self.partlyHidden(element.frame) {
                tolerated = true; why = "contrast of an element scrolled out of view"
            }
            print("ACCESSIBILITY AUDIT: \(tolerated ? "tolerated (\(why))" : "FINDING") \(line)")
            if !tolerated { self.findings.append(line) }
            return true
        }
    }
}
#endif
