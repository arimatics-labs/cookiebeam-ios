import Foundation

/// Renders the limited HTML the banner texts may contain (`a`, `b`/`strong`, `i`/`em`, `br`, `p`),
/// as on the web banner. Other tags are dropped and their text kept. Links are kept only for
/// `http`, `https` and `mailto` URLs.
public enum LimitedHTML {
    /// A run of text with uniform formatting.
    public struct Run: Equatable, Sendable {
        public var text: String
        public var bold: Bool
        public var italic: Bool
        public var link: URL?

        public init(text: String, bold: Bool = false, italic: Bool = false, link: URL? = nil) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.link = link
        }
    }

    private static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    /// Splits `html` into formatted runs.
    public static func runs(_ html: String) -> [Run] {
        var runs: [Run] = []
        var bold = 0
        var italic = 0
        var link: URL?
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            runs.append(Run(text: decodeEntities(buffer), bold: bold > 0, italic: italic > 0, link: link))
            buffer = ""
        }

        var index = html.startIndex
        while index < html.endIndex {
            let character = html[index]
            if character == "<", let close = html[index...].firstIndex(of: ">") {
                let tag = String(html[html.index(after: index)..<close])
                let (name, closing) = tagName(tag)
                switch name {
                case "br":
                    buffer.append("\n")
                case "p":
                    if closing { buffer.append("\n") }
                case "b", "strong":
                    flush()
                    bold = max(0, bold + (closing ? -1 : 1))
                case "i", "em":
                    flush()
                    italic = max(0, italic + (closing ? -1 : 1))
                case "a":
                    flush()
                    link = closing ? nil : href(in: tag)
                default:
                    break
                }
                index = html.index(after: close)
            } else {
                buffer.append(character)
                index = html.index(after: index)
            }
        }
        flush()
        return runs
    }

    /// The text without markup.
    public static func plainText(_ html: String) -> String {
        runs(html).map(\.text).joined()
    }

    /// An `AttributedString` for SwiftUI `Text`, with bold, italic and tappable links.
    public static func attributedString(_ html: String) -> AttributedString {
        var result = AttributedString()
        for run in runs(html) {
            var part = AttributedString(run.text)
            var intent: InlinePresentationIntent = []
            if run.bold { intent.insert(.stronglyEmphasized) }
            if run.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { part.inlinePresentationIntent = intent }
            if let link = run.link { part.link = link }
            result.append(part)
        }
        return result
    }

    private static func tagName(_ tag: String) -> (name: String, closing: Bool) {
        var body = tag.trimmingCharacters(in: .whitespaces)
        let closing = body.hasPrefix("/")
        if closing { body.removeFirst() }
        let name = body.prefix { $0.isLetter }.lowercased()
        return (name, closing)
    }

    private static func href(in tag: String) -> URL? {
        guard let range = tag.range(of: "href=", options: .caseInsensitive) else { return nil }
        var rest = tag[range.upperBound...]
        guard let quote = rest.first, quote == "\"" || quote == "'" else { return nil }
        rest = rest.dropFirst()
        guard let end = rest.firstIndex(of: quote) else { return nil }
        let value = decodeEntities(String(rest[..<end]))
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) else {
            return nil
        }
        return url
    }

    private static func decodeEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: "\u{00A0}")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
