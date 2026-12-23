import Foundation

/// How a stored consent state came about. Raw values match the Android SDK's persisted names.
public enum ConsentMethod: String, Codable, Sendable {
    case acceptAll = "ACCEPT_ALL"
    case rejectAll = "REJECT_ALL"
    case custom = "CUSTOM"
    /// Granted automatically because the visitor's region hides the banner. Never logged as a user choice.
    case autoGrant = "AUTO_GRANT"
}

/// A consent decision as persisted on the device.
public struct ConsentState: Codable, Equatable, Sendable {
    /// Version of the persisted JSON format (not the server contract).
    public static let storageSchema = 1

    /// Stable per device and banner; kept across later changes.
    public let consentId: String
    /// Every category of the config at decision time mapped to granted/denied. Required
    /// categories are always true.
    public let choices: [String: Bool]
    /// When the decision was made, in milliseconds since 1970.
    public let decidedAtEpochMs: Int64
    /// `version.consentRevision` the decision was made under.
    public let consentRevision: Int
    /// `version.configHash` at decision time (informational).
    public let configHash: String
    /// The matched regional rule at decision time, nil for the fallback.
    public let regionalRuleId: String?
    public let language: String
    public let method: ConsentMethod
    public let schema: Int

    public init(
        consentId: String,
        choices: [String: Bool],
        decidedAtEpochMs: Int64,
        consentRevision: Int,
        configHash: String,
        regionalRuleId: String? = nil,
        language: String,
        method: ConsentMethod,
        schema: Int = ConsentState.storageSchema
    ) {
        self.consentId = consentId
        self.choices = choices
        self.decidedAtEpochMs = decidedAtEpochMs
        self.consentRevision = consentRevision
        self.configHash = configHash
        self.regionalRuleId = regionalRuleId
        self.language = language
        self.method = method
        self.schema = schema
    }

    private enum CodingKeys: String, CodingKey {
        case consentId, choices, decidedAtEpochMs, consentRevision, configHash, regionalRuleId, language, method, schema
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        consentId = try c.decode(String.self, forKey: .consentId)
        choices = try c.decode([String: Bool].self, forKey: .choices)
        decidedAtEpochMs = try c.decode(Int64.self, forKey: .decidedAtEpochMs)
        consentRevision = try c.decode(Int.self, forKey: .consentRevision)
        configHash = try c.decode(String.self, forKey: .configHash)
        regionalRuleId = try c.decodeIfPresent(String.self, forKey: .regionalRuleId)
        language = try c.decode(String.self, forKey: .language)
        method = try c.decode(ConsentMethod.self, forKey: .method)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? ConsentState.storageSchema
    }

    public func isGranted(_ categoryId: String) -> Bool { choices[categoryId] == true }

    public var grantedCategories: Set<String> { Set(choices.filter { $0.value }.keys) }

    /// Whether a person actively chose this state (false for a hidden-region auto-grant).
    public var isUserDecision: Bool { method != .autoGrant }

    /// JSON as stored on the device (sorted keys, so the output is stable).
    public func toJson() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Encoding plain strings, numbers and booleans cannot fail.
        guard let data = try? encoder.encode(self), let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// Parses a stored state; returns nil for missing, corrupt or future-format data.
    public static func fromJson(_ json: String?) -> ConsentState? {
        guard let json = json, !json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let state = try? JSONDecoder().decode(ConsentState.self, from: Data(json.utf8)) else { return nil }
        return state.schema == storageSchema ? state : nil
    }
}

/// Why the banner must (or need not) be shown. Raw values match the Android SDK.
public enum BannerReason: String, CaseIterable, Sendable {
    case noStoredConsent = "NO_STORED_CONSENT"
    case revisionChanged = "REVISION_CHANGED"
    case regionalRuleChanged = "REGIONAL_RULE_CHANGED"
    case expired = "EXPIRED"
    /// The config gained a category the stored decision never covered.
    case newCategories = "NEW_CATEGORIES"
    /// A stored auto-grant no longer applies because the region now shows the banner.
    case autoGrantNotApplicable = "AUTO_GRANT_NOT_APPLICABLE"
    /// The region hides the banner and there is no valid choice by the user; consent is the
    /// region's auto-grant. A valid user choice in a hidden region reports ``upToDate``.
    case hiddenRegion = "HIDDEN_REGION"
    case upToDate = "UP_TO_DATE"

    public var needsBanner: Bool {
        switch self {
        case .hiddenRegion, .upToDate: return false
        default: return true
        }
    }
}

public struct BannerDecision: Equatable, Sendable {
    public let reason: BannerReason
    public var needsBanner: Bool { reason.needsBanner }

    public init(reason: BannerReason) {
        self.reason = reason
    }
}

/// Pure decision logic: does the app need to ask for consent?
public enum ConsentDecider {
    static let dayMs: Int64 = 24 * 60 * 60 * 1000

    public static func evaluate(_ config: MobileConfig, stored: ConsentState?, now nowEpochMs: Int64) -> BannerDecision {
        if !config.regional.showBanner {
            // Like the web runtime, a hidden region only auto-grants while there is no valid user
            // consent: a choice made in the preferences screen still wins.
            if let stored = stored, stored.isUserDecision, isCurrent(config, stored: stored, now: nowEpochMs) {
                return BannerDecision(reason: .upToDate)
            }
            return BannerDecision(reason: .hiddenRegion)
        }
        guard let stored = stored else { return BannerDecision(reason: .noStoredConsent) }
        if !stored.isUserDecision { return BannerDecision(reason: .autoGrantNotApplicable) }
        if stored.consentRevision != config.version.consentRevision { return BannerDecision(reason: .revisionChanged) }
        if stored.regionalRuleId != config.regional.ruleId { return BannerDecision(reason: .regionalRuleChanged) }
        if isExpired(config, stored: stored, now: nowEpochMs) { return BannerDecision(reason: .expired) }
        let undecided = config.categories.contains { category in
            !category.required && stored.choices[category.id] == nil && isScoped(config, categoryId: category.id)
        }
        if undecided { return BannerDecision(reason: .newCategories) }
        return BannerDecision(reason: .upToDate)
    }

    /// Same consent revision and regional rule as `config`, and not expired.
    public static func isCurrent(_ config: MobileConfig, stored: ConsentState, now nowEpochMs: Int64) -> Bool {
        stored.consentRevision == config.version.consentRevision &&
            stored.regionalRuleId == config.regional.ruleId &&
            !isExpired(config, stored: stored, now: nowEpochMs)
    }

    public static func isExpired(_ config: MobileConfig, stored: ConsentState, now nowEpochMs: Int64) -> Bool {
        nowEpochMs >= stored.decidedAtEpochMs + Int64(config.effectiveExpiryDays) * dayMs
    }

    /// False for a non-required category the region does not put under consent.
    public static func isScoped(_ config: MobileConfig, categoryId: String) -> Bool {
        guard let scoped = config.regional.scopedCategories else { return true }
        return scoped.contains(categoryId)
    }

    /// The categories in effect: required ones, the region's unscoped ones and, when a stored
    /// decision is still valid, the granted choices; otherwise the region's pre-decision default
    /// (``Regional/defaultGrantedCategories``).
    public static func effectiveGrantedCategories(_ config: MobileConfig, stored: ConsentState?, now nowEpochMs: Int64) -> Set<String> {
        let known = Set(config.categories.map(\.id))
        var base = config.requiredCategoryIds
        base.formUnion(config.categories.filter { !$0.required && !isScoped(config, categoryId: $0.id) }.map(\.id))
        let decision = evaluate(config, stored: stored, now: nowEpochMs)
        if let stored = stored, decision.reason == .upToDate || decision.reason == .newCategories {
            // NEW_CATEGORIES: keep honouring the still-valid choices while the new category is undecided.
            base.formUnion(stored.grantedCategories.filter { known.contains($0) })
        } else {
            base.formUnion(config.regional.defaultGrantedCategories.filter { known.contains($0) })
        }
        return base
    }
}
