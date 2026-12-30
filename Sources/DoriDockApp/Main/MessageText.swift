import AppKit
import DoriDockCore

extension NSAttributedString.Key {
    /// Marks the run of a file token. The value is a `MessageFileToken`.
    static let messageFile = NSAttributedString.Key("DoriDockMessageFile")
}

final class MessageFileToken: NSObject, Identifiable, MediaToken {
    let file: FileReference

    init(_ file: FileReference) {
        self.file = file
    }

    var url: URL { URL(fileURLWithPath: file.path, isDirectory: false) }
    var kind: AttachmentKind { file.kind }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? MessageFileToken)?.file == file
    }

    override var hash: Int { file.path.hashValue ^ file.index }
}

enum MessageText {
    struct Style {
        var font: NSFont
        var color: NSColor
        var linkColor: NSColor
    }

    /// Builds the text of `message`. Untrusted requester text stays literal, so it cannot disguise a link.
    /// Slack text cannot designate files on the owner's Mac: it turns no paths into tokens and links only to the web.
    static func build(_ message: DockMessage, style: Style, home: String) -> NSAttributedString {
        let segments = message.source == .slack
            ? [.text(message.text)]
            : MessageFiles.segments(in: message.text, home: home)
        let result = NSMutableAttributedString()
        for segment in segments {
            switch segment {
            case .text(let text) where message.role == .requester:
                result.append(NSAttributedString(string: text, attributes: [.font: style.font,
                                                                            .foregroundColor: style.color]))
            case .text(let text):
                result.append(markdown(text, style: style, webLinksOnly: message.source == .slack))
            case .file(let file):
                result.append(NSAttributedString(string: file.token, attributes: [
                    .font: NSFont.systemFont(ofSize: style.font.pointSize, weight: .medium),
                    .foregroundColor: style.color,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .messageFile: MessageFileToken(file),
                ]))
            }
        }
        return result
    }

    private static func markdown(_ text: String, style: Style, webLinksOnly: Bool) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let source = text.unicodeScalars.contains("~") ? escapingTildes(text) : text
        let parsed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(text)
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.font: font(style.font, intent),
                                                             .foregroundColor: style.color]
            if let link = run.link, !webLinksOnly || ["http", "https"].contains(link.scheme?.lowercased()) {
                attributes[.link] = link
                attributes[.foregroundColor] = style.linkColor
                // A link colored like the text needs another mark.
                if style.linkColor == style.color {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            result.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attributes))
        }
        return result
    }

    /// The parser reads text between tildes as strikethrough and drops them, so each is escaped, except in
    /// code spans, autolinks and bare links, where text is already literal and an escape would show.
    private static func escapingTildes(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        // The starts of the backtick runs by length, the first one last, so passed runs pop off the end.
        var backtickRuns: [Int: [Int]] = [:]
        var start = scalars.count
        while start > 0 {
            let end = start
            while start > 0, scalars[start - 1] == "`" { start -= 1 }
            if start < end { backtickRuns[end - start, default: []].append(start) } else { start -= 1 }
        }

        var result: [Unicode.Scalar] = []
        result.reserveCapacity(scalars.count)
        var openBrackets = 0
        var index = 0
        while index < scalars.count {
            var end = index + 1
            switch scalars[index] {
            case "\\":
                if end < scalars.count, isASCIIPunctuation(scalars[end]) { end += 1 }
            case "`":
                while end < scalars.count, scalars[end] == "`" { end += 1 }
                let length = end - index
                while let run = backtickRuns[length]?.last, run < end { backtickRuns[length]?.removeLast() }
                if let closing = backtickRuns[length]?.last { end = closing + length }
            case "<":
                end = autolinkEnd(in: scalars, from: index) ?? end
            case "~":
                result.append("\\")
            case "[":
                openBrackets += 1
            case "]":
                openBrackets = max(0, openBrackets - 1)
            default:
                // The parser links no bare link inside brackets.
                if openBrackets == 0 { end = bareLinkEnd(in: scalars, from: index) ?? end }
            }
            result.append(contentsOf: scalars[index..<end])
            index = end
        }
        return String(String.UnicodeScalarView(result))
    }

    private static func isASCIIPunctuation(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "!"..."/", ":"..."@", "["..."`", "{"..."~": true
        default: false
        }
    }

    private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z": true
        default: false
        }
    }

    /// The end of the autolink, such as "<https://example.com>", that opens at `start`.
    private static func autolinkEnd(in scalars: [Unicode.Scalar], from start: Int) -> Int? {
        let rest = scalars[(start + 1)...]
        let scheme = rest.prefix(33).prefix {
            isASCIILetter($0) || ("0"..."9").contains($0) || "+.-".unicodeScalars.contains($0)
        }
        guard (2...32).contains(scheme.count), scheme.first.map(isASCIILetter) == true,
              scheme.endIndex < scalars.count, scalars[scheme.endIndex] == ":" else { return nil }
        let end = rest[scheme.endIndex...].firstIndex { $0.value <= 0x20 || $0.value == 0x7F || $0 == "<" || $0 == ">" }
        guard let end, scalars[end] == ">" else { return nil }
        return end + 1
    }

    /// The end of the text the parser scans for the bare link, such as "https://example.com", that starts at `start`.
    /// A link destination is not one: escapes work there.
    private static func bareLinkEnd(in scalars: [Unicode.Scalar], from start: Int) -> Int? {
        guard "hHfFwW".unicodeScalars.contains(scalars[start]),
              start < 2 || scalars[start - 2] != "]" || scalars[start - 1] != "(" else { return nil }
        let head = String(String.UnicodeScalarView(scalars[start...].prefix(8))).lowercased()
        guard let prefix = ["https://", "http://", "ftp://", "www."].first(where: head.hasPrefix) else { return nil }
        if start > 0 {
            let previous = scalars[start - 1]
            guard prefix == "www." ? isSpace(previous) || "*_~(".unicodeScalars.contains(previous)
                : !isASCIILetter(previous) else { return nil }
        }
        let host = start + prefix.count
        guard host < scalars.count, !isASCIIPunctuation(scalars[host]) else { return nil }
        return scalars[host...].firstIndex { isSpace($0) || $0 == "<" } ?? scalars.count
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar == " " || ("\t"..."\r").contains(scalar)
    }

    private static func font(_ base: NSFont, _ intent: InlinePresentationIntent) -> NSFont {
        var font = intent.contains(.code)
            ? NSFont.monospacedSystemFont(ofSize: base.pointSize, weight: .regular)
            : base
        if intent.contains(.stronglyEmphasized) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        }
        if intent.contains(.emphasized) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }

    @MainActor
    private final class Entry {
        let message: DockMessage
        let text: NSAttributedString
        /// The same text laid out apart from any view, which sizes the bubble.
        lazy var measured = LaidOutText(text)
        lazy var characterEdges = CharacterEdges(text.string)

        init(_ message: DockMessage, _ text: NSAttributedString) {
            self.message = message
            self.text = text
        }
    }

    @MainActor private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 256
        return cache
    }()

    @MainActor
    static func attributed(for message: DockMessage) -> NSAttributedString {
        entry(for: message).text
    }

    @MainActor
    static func measured(_ message: DockMessage) -> LaidOutText {
        entry(for: message).measured
    }

    @MainActor
    static func characterEdges(for message: DockMessage) -> CharacterEdges {
        entry(for: message).characterEdges
    }

    @MainActor
    private static func entry(for message: DockMessage) -> Entry {
        let key = message.id as NSString
        if let entry = cache.object(forKey: key), entry.message.text == message.text,
           entry.message.role == message.role, entry.message.source == message.source {
            return entry
        }
        let entry = Entry(message, build(message, style: style(for: message.role), home: NSHomeDirectory()))
        cache.setObject(entry, forKey: key)
        return entry
    }

    private static func style(for role: MessageRole) -> Style {
        switch role {
        case .owner:
            Style(font: .systemFont(ofSize: NSFont.systemFontSize), color: .white, linkColor: .white)
        case .lane:
            Style(font: .preferredFont(forTextStyle: .callout), color: .labelColor, linkColor: .linkColor)
        case .requester, .dori, .system:
            Style(font: .systemFont(ofSize: NSFont.systemFontSize), color: .labelColor, linkColor: .linkColor)
        }
    }
}
