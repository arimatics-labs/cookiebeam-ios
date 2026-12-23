import Foundation

// Platform-neutral view models for a consent UI. Mirrors `ConsentUi.kt` (Android).
//
// `CookieBeamUI.ConsentSheet` renders these with SwiftUI; an app with its own screen can render
// them with anything. Building them here keeps the rules in one tested place:
// - copy comes from the server's resolved language (regional overrides are already applied
//   server side);
// - "Accept all" and "Reject all" are always both present on the first layer, with the same
//   prominence;
// - required and region-unscoped categories are shown on and locked;
// - toggles start from the stored choice, else the server's `defaultEnabled` (already
//   region-aware); opt-in regions always start optional categories off.

public struct BannerUiModel: Equatable, Sendable {
    public let title: String
    public let description: RichText
    public let acceptAllLabel: String
    public let rejectAllLabel: String
    public let preferencesLabel: String
    /// Accessibility label of a close control, or nil when the banner has none.
    public let closeLabel: String?
    public let privacyPolicyUrl: String?
    /// US privacy: offer a "Do Not Sell or Share" entry point (opens the preferences screen).
    public let showDoNotSellLink: Bool
    public let language: String
}

public struct CategoryToggle: Equatable, Sendable {
    public let id: String
    public let name: String
    public let description: RichText
    public var checked: Bool
    /// Shown but not changeable (required, or not under consent in this region).
    public let locked: Bool
}

public struct PreferencesUiModel: Equatable, Sendable {
    public let title: String
    public let categories: [CategoryToggle]
    public let acceptAllLabel: String
    public let rejectAllLabel: String
    public let saveLabel: String
    public let closeLabel: String?
    public let language: String

    /// The choices currently shown, ready for ``CookieBeamConsent/save(_:source:)``.
    public func choices() -> [String: Bool] {
        var result: [String: Bool] = [:]
        for category in categories { result[category.id] = category.checked }
        return result
    }

    /// A copy with `categoryId` toggled; locked categories do not change.
    public func toggle(_ categoryId: String, checked: Bool) -> PreferencesUiModel {
        PreferencesUiModel(
            title: title,
            categories: categories.map { category in
                guard category.id == categoryId, !category.locked else { return category }
                var copy = category
                copy.checked = checked
                return copy
            },
            acceptAllLabel: acceptAllLabel,
            rejectAllLabel: rejectAllLabel,
            saveLabel: saveLabel,
            closeLabel: closeLabel,
            language: language
        )
    }
}

public enum ConsentUi {
    public static func banner(_ config: MobileConfig) -> BannerUiModel {
        let texts = config.texts.banner
        return BannerUiModel(
            title: texts.title,
            description: RichText.parse(texts.description),
            acceptAllLabel: texts.acceptAll,
            rejectAllLabel: texts.rejectAll,
            preferencesLabel: texts.showPreferences,
            closeLabel: texts.closeLabel,
            privacyPolicyUrl: config.links.privacyPolicyUrl.flatMap { RichText.isSafeUrl($0) ? $0 : nil },
            showDoNotSellLink: config.regional.showDoNotSellLink,
            language: config.language.resolved
        )
    }

    public static func preferences(_ config: MobileConfig, stored: ConsentState?) -> PreferencesUiModel {
        let texts = config.texts.preferences
        let toggles = config.categories.map { category -> CategoryToggle in
            let locked = category.required || !ConsentDecider.isScoped(config, categoryId: category.id)
            let checked: Bool
            if locked {
                checked = true
            } else if let stored = stored, stored.isUserDecision, stored.choices[category.id] != nil {
                checked = stored.isGranted(category.id)
            } else if config.regional.consentModel == .optIn {
                // The server already sends defaultEnabled = false in opt-in regions; this guards
                // older configs so an opt-in region never pre-ticks a category.
                checked = false
            } else {
                checked = category.defaultEnabled
            }
            let name = category.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? category.id : category.name
            return CategoryToggle(
                id: category.id,
                name: name,
                description: RichText.parse(category.description),
                checked: checked,
                locked: locked
            )
        }
        return PreferencesUiModel(
            title: texts.title,
            categories: toggles,
            acceptAllLabel: texts.acceptAll,
            rejectAllLabel: texts.rejectAll,
            saveLabel: texts.save,
            closeLabel: texts.closeLabel,
            language: config.language.resolved
        )
    }
}

/// Text with the limited markup the CookieBeam banner allows (`a`, `b`/`strong`, `i`/`em`, `br`,
/// `p`). Everything else is dropped as markup and kept as text; nothing is ever interpreted as
/// executable content. Links are kept only for `https:`, `http:` and `mailto:` URLs.
public struct RichText: Equatable, Sendable {
    public struct Span: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool
        /// Link target, already restricted to safe schemes.
        public var url: String?

        public init(text: String, bold: Bool = false, italic: Bool = false, url: String? = nil) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.url = url
        }
    }

    public let spans: [Span]

    public init(spans: [Span]) {
        self.spans = spans
    }

    /// The text without markup.
    public var plainText: String { spans.map(\.text).joined() }

    // Compiled once; NSRegularExpression is immutable and thread-safe after creation.
    private static let tag = try! NSRegularExpression(pattern: "<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>")
    private static let href = try! NSRegularExpression(
        pattern: #"href\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))"#,
        options: [.caseInsensitive]
    )
    private static let entity = try! NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);")
    private static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]

    public static func isSafeUrl(_ url: String) -> Bool {
        let lower = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:")
    }

    public static func parse(_ html: String) -> RichText {
        let source = html as NSString
        var spans: [Span] = []
        var bold = 0
        var italic = 0
        var link: String?
        var index = 0

        func emit(_ raw: String) {
            if raw.isEmpty { return }
            let text = decode(raw)
            if let last = spans.last, last.bold == (bold > 0), last.italic == (italic > 0), last.url == link {
                spans[spans.count - 1].text = last.text + text
            } else {
                spans.append(Span(text: text, bold: bold > 0, italic: italic > 0, url: link))
            }
        }

        for match in tag.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            emit(source.substring(with: NSRange(location: index, length: match.range.location - index)))
            index = match.range.location + match.range.length
            let closing = source.substring(with: match.range(at: 1)) == "/"
            switch source.substring(with: match.range(at: 2)).lowercased() {
            case "b", "strong":
                bold = max(0, bold + (closing ? -1 : 1))
            case "i", "em":
                italic = max(0, italic + (closing ? -1 : 1))
            case "br":
                emit("\n")
            case "p":
                if closing { emit("\n\n") }
            case "a":
                if closing {
                    link = nil
                } else {
                    link = hrefValue(source.substring(with: match.range(at: 3)))
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .flatMap { isSafeUrl($0) ? $0 : nil }
                }
            default:
                break
            }
        }
        emit(source.substring(from: index))

        // Trailing paragraph breaks are layout noise.
        while let last = spans.last {
            var text = last.text
            while text.hasSuffix("\n") { text.removeLast() }
            if text == last.text { break }
            if text.isEmpty {
                spans.removeLast()
            } else {
                spans[spans.count - 1].text = text
            }
        }
        return RichText(spans: spans)
    }

    private static func hrefValue(_ attributes: String) -> String? {
        let source = attributes as NSString
        guard let match = href.firstMatch(in: attributes, range: NSRange(location: 0, length: source.length)) else { return nil }
        for group in 2...4 {
            let range = match.range(at: group)
            if range.location != NSNotFound, range.length > 0 { return decode(source.substring(with: range)) }
        }
        return decode("")
    }

    private static func decode(_ text: String) -> String {
        let source = text as NSString
        var result = ""
        var index = 0
        for match in entity.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: index, length: match.range.location - index))
            index = match.range.location + match.range.length
            let whole = source.substring(with: match.range)
            let name = source.substring(with: match.range(at: 1))
            var codePoint: UInt32?
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                codePoint = UInt32(name.dropFirst(2), radix: 16)
            } else if name.hasPrefix("#") {
                codePoint = UInt32(name.dropFirst())
            }
            if let codePoint = codePoint, codePoint != 0, let scalar = Unicode.Scalar(codePoint) {
                result.unicodeScalars.append(scalar)
            } else if name.hasPrefix("#") {
                result += whole
            } else {
                result += named[name.lowercased()] ?? whole
            }
        }
        result += source.substring(from: index)
        return result
    }
}
