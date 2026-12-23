// Linux-only stand-in for the part of Apple's XCUITest API that the policy tests use
// (Tests/CookieBeamUITests/Tcf/Policy). scripts/typecheck-ui-tests.sh type-checks those tests
// against it, so a typo, a missing helper or a wrong argument is caught on a Linux runner and not
// by a 15-minute hosted Mac run. It is never compiled into a product or run: every body traps.
//
// Keep the signatures equal to Apple's. When a test needs an API that is missing here, add its real
// signature; do not loosen one to make a test compile.
import Foundation
import XCTest

public struct CGVector { public var dx: Double; public var dy: Double; public init(dx: Double, dy: Double) { self.dx = dx; self.dy = dy } }

// swift-corelibs-foundation has no format-string predicates; this shadows Foundation's class here.
public final class NSPredicate { public init(format: String, _ arguments: CVarArg...) {} }

public final class XCUIScreenshot {}
public final class XCUICoordinate {
    public func tap() { fatalError() }
    public func press(forDuration duration: TimeInterval, thenDragTo other: XCUICoordinate,
                      withVelocity velocity: XCUIGestureVelocity, thenHoldForDuration hold: TimeInterval) { fatalError() }
}

public class XCUIElementQuery {
    public var firstMatch: XCUIElement { fatalError() }
    public var element: XCUIElement { fatalError() }
    public var count: Int { fatalError() }
    public var allElementsBoundByIndex: [XCUIElement] { fatalError() }
    public subscript(_ identifier: String) -> XCUIElement { fatalError() }
    public func matching(identifier: String) -> XCUIElementQuery { fatalError() }
    public func matching(_ predicate: NSPredicate) -> XCUIElementQuery { fatalError() }
    public func children(matching type: XCUIElement.ElementType) -> XCUIElementQuery { fatalError() }
}

public class XCUIElement {
    public enum ElementType: UInt { case any = 0, other = 1, window = 4, navigationBar = 21, button = 9, `switch` = 40, staticText = 48 }
    public var exists: Bool { fatalError() }
    public var isHittable: Bool { fatalError() }
    public var label: String { fatalError() }
    public var identifier: String { fatalError() }
    public var value: Any? { fatalError() }
    public var frame: CGRect { fatalError() }
    public var elementType: ElementType { fatalError() }
    public var debugDescription: String { fatalError() }
    public var buttons: XCUIElementQuery { fatalError() }
    public var staticTexts: XCUIElementQuery { fatalError() }
    public var otherElements: XCUIElementQuery { fatalError() }
    public var switches: XCUIElementQuery { fatalError() }
    public var windows: XCUIElementQuery { fatalError() }
    public var navigationBars: XCUIElementQuery { fatalError() }
    public func descendants(matching type: ElementType) -> XCUIElementQuery { fatalError() }
    public func children(matching type: ElementType) -> XCUIElementQuery { fatalError() }
    public func waitForExistence(timeout: TimeInterval) -> Bool { fatalError() }
    public func coordinate(withNormalizedOffset offset: CGVector) -> XCUICoordinate { fatalError() }
    public func screenshot() -> XCUIScreenshot { fatalError() }
    public func tap() { fatalError() }
    public func swipeUp() { fatalError() }
    public func swipeUp(velocity: XCUIGestureVelocity) { fatalError() }
    public func swipeDown() { fatalError() }
    public func swipeDown(velocity: XCUIGestureVelocity) { fatalError() }
}

public struct XCUIAccessibilityAuditType: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let contrast = XCUIAccessibilityAuditType(rawValue: 1 << 0)
    public static let elementDetection = XCUIAccessibilityAuditType(rawValue: 1 << 1)
    public static let hitRegion = XCUIAccessibilityAuditType(rawValue: 1 << 2)
    public static let sufficientElementDescription = XCUIAccessibilityAuditType(rawValue: 1 << 3)
    public static let dynamicType = XCUIAccessibilityAuditType(rawValue: 1 << 16)
    public static let textClipped = XCUIAccessibilityAuditType(rawValue: 1 << 17)
    public static let trait = XCUIAccessibilityAuditType(rawValue: 1 << 18)
    public static let all = XCUIAccessibilityAuditType(rawValue: ~0)
}

public final class XCUIAccessibilityAuditIssue {
    public var element: XCUIElement? { fatalError() }
    public var compactDescription: String { fatalError() }
    public var detailedDescription: String { fatalError() }
    public var auditType: XCUIAccessibilityAuditType { fatalError() }
}

public final class XCUIApplication: XCUIElement {
    public var launchEnvironment: [String: String] = [:]
    public var launchArguments: [String] = []
    public override init() {}
    public func launch() { fatalError() }
    public func terminate() { fatalError() }
    public func performAccessibilityAudit(for auditTypes: XCUIAccessibilityAuditType = .all,
                                          _ issueHandler: ((XCUIAccessibilityAuditIssue) throws -> Bool)? = nil) throws { fatalError() }
}

public final class XCTAttachment {
    public enum Lifetime { case deleteOnSuccess, keepAlways }
    public var name: String?
    public var lifetime: Lifetime = .deleteOnSuccess
    public init(screenshot: XCUIScreenshot) {}
}

extension XCTestCase {
    public func add(_ attachment: XCTAttachment) { fatalError() }
}

/// XCTest: `struct XCUIGestureVelocity` (points per second) with `.default`, `.slow` and `.fast`.
public struct XCUIGestureVelocity: Sendable {
    public static let `default` = XCUIGestureVelocity()
    public static let slow = XCUIGestureVelocity()
    public static let fast = XCUIGestureVelocity()
}
