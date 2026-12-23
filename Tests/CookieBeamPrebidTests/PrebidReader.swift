#if canImport(UIKit) && canImport(PrebidMobile)
import PrebidMobile
// Test-only public consumer. Confirmed against the official API reference:
// https://docs.prebid.org/prebid-mobile-ios/Classes/Targeting.html
// No setters: consume IAB keys through the SDK just as an app's advertising SDK does.
enum PrebidReader {
    static var deviceAccess: Bool? { Targeting.shared.getDeviceAccessConsent() }
    static var gdprApplies: Bool? { Targeting.shared.subjectToGDPR }
    static var tcString: String? { Targeting.shared.gdprConsentString }
    static var purposeConsents: String? { Targeting.shared.purposeConsents }
}
#endif
