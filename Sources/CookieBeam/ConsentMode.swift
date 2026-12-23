import Foundation

/// Google Consent Mode v2 consent types. The raw value is the name used in the CookieBeam
/// config and by gtag (`ad_storage`, …).
public enum ConsentModeKey: String, CaseIterable, Codable, Sendable {
    case adStorage = "ad_storage"
    case adUserData = "ad_user_data"
    case adPersonalization = "ad_personalization"
    case analyticsStorage = "analytics_storage"
    case functionalityStorage = "functionality_storage"
    case personalizationStorage = "personalization_storage"
    case securityStorage = "security_storage"

    /// Name used in the CookieBeam config and by gtag.
    public var wireName: String { rawValue }

    /// Android `FirebaseAnalytics.ConsentType` constant name, or nil for types Firebase
    /// Analytics does not accept. Kept for parity with the Android SDK.
    public var firebaseTypeName: String? {
        switch self {
        case .adStorage: return "AD_STORAGE"
        case .adUserData: return "AD_USER_DATA"
        case .adPersonalization: return "AD_PERSONALIZATION"
        case .analyticsStorage: return "ANALYTICS_STORAGE"
        case .functionalityStorage: return nil
        case .personalizationStorage: return nil
        case .securityStorage: return nil
        }
    }

    /// Raw value of the iOS `FirebaseAnalytics.ConsentType` for this key (equal to the
    /// wire name), or nil for types Firebase Analytics does not accept.
    public var firebaseConsentType: String? {
        firebaseTypeName == nil ? nil : rawValue
    }

    /// The ad keys Apple's App Tracking Transparency can veto; see ``ConsentModeState/limitedByTrackingAuthorization(_:)``.
    public static let adKeys: [ConsentModeKey] = [.adStorage, .adUserData, .adPersonalization]
}

/// A full Consent Mode v2 state: every key is granted (`true`) or denied (`false`).
public struct ConsentModeState: Equatable, Sendable {
    /// Whether the banner has Google Consent Mode turned on. When false, apps should not
    /// forward the state to Google SDKs.
    public let enabled: Bool
    public let values: [ConsentModeKey: Bool]

    public init(enabled: Bool, values: [ConsentModeKey: Bool]) {
        self.enabled = enabled
        self.values = values
    }

    public func isGranted(_ key: ConsentModeKey) -> Bool { values[key] == true }

    /// The keys currently granted.
    public var grantedKeys: Set<ConsentModeKey> { Set(values.filter { $0.value }.keys) }

    /// `ad_storage -> "granted"` style map, as gtag and the web runtime use.
    public func toWireMap() -> [String: String] {
        var map: [String: String] = [:]
        for key in ConsentModeKey.allCases {
            map[key.rawValue] = isGranted(key) ? "granted" : "denied"
        }
        return map
    }

    /// The subset Firebase Analytics accepts, keyed by the iOS `ConsentType` raw value
    /// (`ad_storage`, `ad_user_data`, `ad_personalization`, `analytics_storage`);
    /// `true` means `ConsentStatus.granted`.
    ///
    /// ```swift
    /// import FirebaseAnalytics
    ///
    /// func applyFirebaseConsent(_ state: ConsentModeState) {
    ///     guard state.enabled else { return }
    ///     var settings: [ConsentType: ConsentStatus] = [:]
    ///     for (type, granted) in state.toFirebaseConsent() {
    ///         settings[ConsentType(rawValue: type)] = granted ? .granted : .denied
    ///     }
    ///     Analytics.setConsent(settings)
    /// }
    /// ```
    public func toFirebaseConsent() -> [String: Bool] {
        var map: [String: Bool] = [:]
        for key in ConsentModeKey.allCases {
            if let type = key.firebaseConsentType { map[type] = isGranted(key) }
        }
        return map
    }

    /// The same state with the three ad keys denied unless App Tracking Transparency is
    /// authorized. Conservative helper for apps that want ATT to veto ad signals; pass
    /// `ATTrackingManager.trackingAuthorizationStatus == .authorized`. See the
    /// "App Tracking Transparency" article.
    public func limitedByTrackingAuthorization(_ authorized: Bool) -> ConsentModeState {
        guard !authorized else { return self }
        var limited = values
        for key in ConsentModeKey.adKeys { limited[key] = false }
        return ConsentModeState(enabled: enabled, values: limited)
    }
}

/// Maps CookieBeam categories to Consent Mode v2 using the keys the server publishes per category.
public enum ConsentModeMapper {
    /// Every key denied, then granted for each key of each granted category.
    public static func forCategories(_ config: MobileConfig, granted grantedCategories: Set<String>) -> ConsentModeState {
        var granted = Set<ConsentModeKey>()
        for category in config.categories where grantedCategories.contains(category.id) {
            granted.formUnion(category.consentModeKeyValues)
        }
        var values: [ConsentModeKey: Bool] = [:]
        for key in ConsentModeKey.allCases { values[key] = granted.contains(key) }
        return ConsentModeState(enabled: config.consentMode.enabled, values: values)
    }
}
