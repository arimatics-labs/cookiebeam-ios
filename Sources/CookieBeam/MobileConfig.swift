import Foundation

/// The `schemaVersion` 1 config served by `GET /api/v1/mobile/config`.
///
/// Mirrors `lib/mobile/config-contract.ts` in the CookieBeam app and `MobileConfig` in the
/// Android core. Unknown fields are ignored so additive server changes do not break old SDKs;
/// enum-like values the SDK does not know fall back to the most protective reading.
public struct MobileConfig: Codable, Equatable, Sendable {
    /// The only contract version this SDK reads.
    public static let supportedSchemaVersion = 1

    public let schemaVersion: Int
    public let banner: BannerRef
    public let environment: EnvironmentInfo
    public let version: VersionInfo
    public let consent: ConsentSettings
    public let language: LanguageInfo
    public let texts: Texts
    public let categories: [ConsentCategory]
    public let consentMode: ConsentModeConfig
    public let regional: Regional
    public let links: Links
    /// The banner's design from the dashboard (#5953); nil from servers that predate it.
    public let appearance: Appearance?

    public init(
        schemaVersion: Int,
        banner: BannerRef,
        environment: EnvironmentInfo,
        version: VersionInfo,
        consent: ConsentSettings,
        language: LanguageInfo,
        texts: Texts,
        categories: [ConsentCategory],
        consentMode: ConsentModeConfig,
        regional: Regional,
        links: Links = Links(),
        appearance: Appearance? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.banner = banner
        self.environment = environment
        self.version = version
        self.consent = consent
        self.language = language
        self.texts = texts
        self.categories = categories
        self.consentMode = consentMode
        self.regional = regional
        self.links = links
        self.appearance = appearance
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, banner, environment, version, consent, language, texts, categories, consentMode, regional, links, appearance
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        banner = try c.decode(BannerRef.self, forKey: .banner)
        environment = try c.decode(EnvironmentInfo.self, forKey: .environment)
        version = try c.decode(VersionInfo.self, forKey: .version)
        consent = try c.decode(ConsentSettings.self, forKey: .consent)
        language = try c.decode(LanguageInfo.self, forKey: .language)
        texts = try c.decode(Texts.self, forKey: .texts)
        categories = try c.decode([ConsentCategory].self, forKey: .categories)
        consentMode = try c.decode(ConsentModeConfig.self, forKey: .consentMode)
        regional = try c.decode(Regional.self, forKey: .regional)
        links = try c.decodeIfPresent(Links.self, forKey: .links) ?? Links()
        // A malformed design never costs the config: it only drops the design.
        appearance = (try? c.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? nil
    }

    /// Categories the user cannot refuse.
    public var requiredCategoryIds: Set<String> {
        Set(categories.filter(\.required).map(\.id))
    }

    /// Consent lifetime for this visitor: the region's override, else the banner's.
    public var effectiveExpiryDays: Int {
        regional.consentExpiryDays ?? consent.expiresAfterDays
    }

    public func category(_ id: String) -> ConsentCategory? {
        categories.first { $0.id == id }
    }

    /// Parses and validates a config document.
    ///
    /// - Throws: ``ConfigParseError`` when the JSON is malformed, misses required fields or
    ///   declares a schema version this SDK does not support.
    public static func parse(_ body: String) throws -> MobileConfig {
        try parse(Data(body.utf8))
    }

    /// Parses and validates a config document from raw bytes.
    public static func parse(_ data: Data) throws -> MobileConfig {
        let decoder = JSONDecoder()
        let probe: SchemaProbe
        do {
            probe = try decoder.decode(SchemaProbe.self, from: data)
        } catch {
            throw ConfigParseError(message: "Invalid mobile config: \(error)")
        }
        guard probe.schemaVersion == supportedSchemaVersion else {
            throw ConfigParseError(
                message: "Unsupported mobile config schemaVersion \(probe.schemaVersion); this SDK supports \(supportedSchemaVersion)"
            )
        }
        do {
            return try decoder.decode(MobileConfig.self, from: data)
        } catch {
            throw ConfigParseError(message: "Invalid mobile config: \(error)")
        }
    }

    private struct SchemaProbe: Decodable {
        let schemaVersion: Int
    }
}

/// The config could not be read: malformed, incomplete or an unsupported schema version.
public struct ConfigParseError: Error, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }
}

public struct BannerRef: Codable, Equatable, Sendable {
    /// Public banner id (the one in the CDN loader URL).
    public let publicId: String
    /// Internal banner id; `bannerId` on `POST /api/v1/consent/log`.
    public let id: String

    public init(publicId: String, id: String) {
        self.publicId = publicId
        self.id = id
    }
}

public struct EnvironmentInfo: Codable, Equatable, Sendable {
    public let slug: String
    public let isProduction: Bool

    public init(slug: String, isProduction: Bool) {
        self.slug = slug
        self.isProduction = isProduction
    }
}

public struct VersionInfo: Codable, Equatable, Sendable {
    public let number: Int
    public let publishedAt: String?
    public let configHash: String
    /// Stored consent from another revision is stale (same rule as the web consent cookie).
    public let consentRevision: Int

    public init(number: Int, publishedAt: String? = nil, configHash: String, consentRevision: Int) {
        self.number = number
        self.publishedAt = publishedAt
        self.configHash = configHash
        self.consentRevision = consentRevision
    }
}

public struct ConsentSettings: Codable, Equatable, Sendable {
    public let expiresAfterDays: Int

    public init(expiresAfterDays: Int) {
        self.expiresAfterDays = expiresAfterDays
    }
}

public struct LanguageInfo: Codable, Equatable, Sendable {
    public let requested: String?
    public let resolved: String
    public let `default`: String
    public let available: [String]

    public init(requested: String? = nil, resolved: String, default: String, available: [String] = []) {
        self.requested = requested
        self.resolved = resolved
        self.default = `default`
        self.available = available
    }

    private enum CodingKeys: String, CodingKey { case requested, resolved, `default`, available }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requested = try c.decodeIfPresent(String.self, forKey: .requested)
        resolved = try c.decode(String.self, forKey: .resolved)
        self.default = try c.decode(String.self, forKey: .default)
        available = try c.decodeIfPresent([String].self, forKey: .available) ?? []
    }
}

public struct Texts: Codable, Equatable, Sendable {
    public let banner: BannerTexts
    public let preferences: PreferencesTexts

    public init(banner: BannerTexts, preferences: PreferencesTexts) {
        self.banner = banner
        self.preferences = preferences
    }
}

public struct BannerTexts: Codable, Equatable, Sendable {
    public let title: String
    /// May contain limited HTML (`a`, `b`, `i`, `br`), as on the web banner.
    public let description: String
    public let acceptAll: String
    public let rejectAll: String
    public let showPreferences: String
    public let closeLabel: String?

    public init(title: String, description: String, acceptAll: String, rejectAll: String, showPreferences: String, closeLabel: String? = nil) {
        self.title = title
        self.description = description
        self.acceptAll = acceptAll
        self.rejectAll = rejectAll
        self.showPreferences = showPreferences
        self.closeLabel = closeLabel
    }
}

public struct PreferencesTexts: Codable, Equatable, Sendable {
    public let title: String
    public let acceptAll: String
    public let rejectAll: String
    public let save: String
    public let closeLabel: String?

    public init(title: String, acceptAll: String, rejectAll: String, save: String, closeLabel: String? = nil) {
        self.title = title
        self.acceptAll = acceptAll
        self.rejectAll = rejectAll
        self.save = save
        self.closeLabel = closeLabel
    }
}

/// A consent category (`Category` in the Android SDK; renamed because `Category` clashes with the
/// Objective-C runtime type that Foundation re-exports).
public struct ConsentCategory: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let required: Bool
    /// Initial toggle position in a preferences UI.
    public let defaultEnabled: Bool
    public let name: String
    public let description: String
    /// Raw Consent Mode v2 key names; see ``consentModeKeyValues``.
    public let consentModeKeyNames: [String]

    public init(id: String, required: Bool, defaultEnabled: Bool, name: String, description: String = "", consentModeKeyNames: [String] = []) {
        self.id = id
        self.required = required
        self.defaultEnabled = defaultEnabled
        self.name = name
        self.description = description
        self.consentModeKeyNames = consentModeKeyNames
    }

    private enum CodingKeys: String, CodingKey {
        case id, required, defaultEnabled, name, description
        case consentModeKeyNames = "consentModeKeys"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        required = try c.decode(Bool.self, forKey: .required)
        defaultEnabled = try c.decode(Bool.self, forKey: .defaultEnabled)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        consentModeKeyNames = try c.decodeIfPresent([String].self, forKey: .consentModeKeyNames) ?? []
    }

    /// Known Consent Mode v2 keys this category grants (unknown names are skipped).
    public var consentModeKeyValues: [ConsentModeKey] {
        consentModeKeyNames.compactMap(ConsentModeKey.init(rawValue:))
    }
}

public struct ConsentModeConfig: Codable, Equatable, Sendable {
    public let enabled: Bool
    /// Wire map of Consent Mode key to `granted` / `denied`.
    public let defaultValues: [String: String]

    public init(enabled: Bool, defaultValues: [String: String] = [:]) {
        self.enabled = enabled
        self.defaultValues = defaultValues
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case defaultValues = "defaults"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        defaultValues = try c.decodeIfPresent([String: String].self, forKey: .defaultValues) ?? [:]
    }

    /// The region-aware Consent Mode default; missing or unknown values read as denied.
    public var defaults: ConsentModeState {
        var values: [ConsentModeKey: Bool] = [:]
        for key in ConsentModeKey.allCases {
            values[key] = defaultValues[key.rawValue] == "granted"
        }
        return ConsentModeState(enabled: enabled, values: values)
    }
}

/// How consent works for the visitor's region.
public enum ConsentModel: String, Sendable {
    /// Nothing optional runs until the user grants it.
    case optIn = "opt-in"
    /// Optional categories enabled by default run until the user refuses them.
    case optOut = "opt-out"
    /// Everything runs; the banner informs.
    case notice

    /// Unknown values read as ``optIn``, the most protective model.
    public static func fromWire(_ value: String?) -> ConsentModel {
        switch value {
        case "opt-out": return .optOut
        case "notice": return .notice
        default: return .optIn
        }
    }
}

public struct Regional: Codable, Equatable, Sendable {
    public let country: String?
    public let region: String?
    public let matched: Bool
    public let ruleId: String?
    public let frameworkId: String?
    /// Raw `consentModel` value; see ``consentModel``.
    public let consentModelName: String
    public let showBanner: Bool
    public let autoGrantCategories: [String]
    /// Categories in effect before the user decides (always includes required ones).
    public let defaultGrantedCategories: [String]
    /// When non-nil, only these non-required categories need consent; the rest count as granted.
    public let scopedCategories: [String]?
    public let consentExpiryDays: Int?
    public let privacySignalMode: String?
    public let showDoNotSellLink: Bool

    public init(
        country: String? = nil,
        region: String? = nil,
        matched: Bool = false,
        ruleId: String? = nil,
        frameworkId: String? = nil,
        consentModelName: String = "opt-in",
        showBanner: Bool = true,
        autoGrantCategories: [String] = [],
        defaultGrantedCategories: [String] = [],
        scopedCategories: [String]? = nil,
        consentExpiryDays: Int? = nil,
        privacySignalMode: String? = nil,
        showDoNotSellLink: Bool = false
    ) {
        self.country = country
        self.region = region
        self.matched = matched
        self.ruleId = ruleId
        self.frameworkId = frameworkId
        self.consentModelName = consentModelName
        self.showBanner = showBanner
        self.autoGrantCategories = autoGrantCategories
        self.defaultGrantedCategories = defaultGrantedCategories
        self.scopedCategories = scopedCategories
        self.consentExpiryDays = consentExpiryDays
        self.privacySignalMode = privacySignalMode
        self.showDoNotSellLink = showDoNotSellLink
    }

    private enum CodingKeys: String, CodingKey {
        case country, region, matched, ruleId, frameworkId
        case consentModelName = "consentModel"
        case showBanner, autoGrantCategories, defaultGrantedCategories, scopedCategories
        case consentExpiryDays, privacySignalMode, showDoNotSellLink
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        country = try c.decodeIfPresent(String.self, forKey: .country)
        region = try c.decodeIfPresent(String.self, forKey: .region)
        matched = try c.decodeIfPresent(Bool.self, forKey: .matched) ?? false
        ruleId = try c.decodeIfPresent(String.self, forKey: .ruleId)
        frameworkId = try c.decodeIfPresent(String.self, forKey: .frameworkId)
        consentModelName = try c.decodeIfPresent(String.self, forKey: .consentModelName) ?? "opt-in"
        showBanner = try c.decodeIfPresent(Bool.self, forKey: .showBanner) ?? true
        autoGrantCategories = try c.decodeIfPresent([String].self, forKey: .autoGrantCategories) ?? []
        defaultGrantedCategories = try c.decodeIfPresent([String].self, forKey: .defaultGrantedCategories) ?? []
        scopedCategories = try c.decodeIfPresent([String].self, forKey: .scopedCategories)
        consentExpiryDays = try c.decodeIfPresent(Int.self, forKey: .consentExpiryDays)
        privacySignalMode = try c.decodeIfPresent(String.self, forKey: .privacySignalMode)
        showDoNotSellLink = try c.decodeIfPresent(Bool.self, forKey: .showDoNotSellLink) ?? false
    }

    public var consentModel: ConsentModel { ConsentModel.fromWire(consentModelName) }
}

public struct Links: Codable, Equatable, Sendable {
    public let privacyPolicyUrl: String?
    public let cookiePolicyUrl: String?

    public init(privacyPolicyUrl: String? = nil, cookiePolicyUrl: String? = nil) {
        self.privacyPolicyUrl = privacyPolicyUrl
        self.cookiePolicyUrl = cookiePolicyUrl
    }
}

/// The banner's design for native screens (#5953). Colors are `#rrggbb`, radii in points.
/// Every field is optional: an unreadable value falls back to the SDK's own look.
public struct Appearance: Codable, Equatable, Sendable {
    public struct ButtonColors: Codable, Equatable, Sendable {
        public let background: String?
        public let text: String?
        public let border: String?
        public init(background: String? = nil, text: String? = nil, border: String? = nil) {
            self.background = background; self.text = text; self.border = border
        }
    }
    public let background: String?
    public let title: String?
    public let text: String?
    public let link: String?
    public let separator: String?
    public let primaryButton: ButtonColors?
    public let secondaryButton: ButtonColors?
    public let cornerRadius: Double?
    public let buttonCornerRadius: Double?

    public init(background: String? = nil, title: String? = nil, text: String? = nil, link: String? = nil,
                separator: String? = nil, primaryButton: ButtonColors? = nil, secondaryButton: ButtonColors? = nil,
                cornerRadius: Double? = nil, buttonCornerRadius: Double? = nil) {
        self.background = background; self.title = title; self.text = text; self.link = link
        self.separator = separator; self.primaryButton = primaryButton; self.secondaryButton = secondaryButton
        self.cornerRadius = cornerRadius; self.buttonCornerRadius = buttonCornerRadius
    }

    /// `#rrggbb` as red, green and blue in 0...1, or nil for anything else.
    public static func rgb(_ hex: String?) -> (red: Double, green: Double, blue: Double)? {
        guard let hex, hex.count == 7, hex.first == "#", let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }
    /// A color the sheet may draw, red, green and blue in 0...1.
    public struct RGB: Equatable, Sendable {
        public let red: Double, green: Double, blue: Double
        var luminance: Double {
            func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        /// WCAG contrast ratio, 1...21.
        public func contrast(with other: RGB) -> Double {
            (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
        }
    }

    /// The colors the consent sheet's first layer uses. Text and links are only ever drawn on the
    /// banner background they were designed for: the background and title come as a pair with at
    /// least 4.5:1 contrast, and the link color only with that background and 4.5:1 against it.
    /// Everything else (the preferences list, the navigation bar and its close action) keeps the
    /// system look, so a dark banner's white links never land on a light system list.
    public struct SheetColors: Equatable, Sendable {
        public let background: RGB?
        public let text: RGB?
        public let link: RGB?
    }

    public var sheetColors: SheetColors {
        func color(_ hex: String?) -> RGB? { Appearance.rgb(hex).map { RGB(red: $0.red, green: $0.green, blue: $0.blue) } }
        guard let bg = color(background), let fg = color(title), fg.contrast(with: bg) >= 4.5 else {
            return SheetColors(background: nil, text: nil, link: nil)
        }
        let link = color(self.link).flatMap { $0.contrast(with: bg) >= 4.5 ? $0 : nil }
        return SheetColors(background: bg, text: fg, link: link)
    }
}
