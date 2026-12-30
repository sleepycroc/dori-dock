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
        // The parser takes text between tildes for strikethrough and drops them, but "3~4" is a range.
        // A stand-in character keeps them literal, also in code and links, where an escape would show.
        var source = text
        var placeholder: String?
        if text.unicodeScalars.contains("~") {
            guard let free = unusedPrivateCharacter(in: text) else {
                return NSAttributedString(string: text, attributes: [.font: style.font, .foregroundColor: style.color])
            }
            source = text.replacingOccurrences(of: "~", with: free, options: .literal)
            placeholder = free
        }
        func restoringTildes(_ string: String) -> String {
            guard let placeholder else { return string }
            return string.replacingOccurrences(of: placeholder, with: "~", options: .literal)
        }
        let encodedPlaceholder = placeholder?.utf8.map { String(format: "%%%02X", $0) }.joined()
        func restoringTildes(_ link: URL) -> URL {
            guard let encodedPlaceholder else { return link }
            let string = restoringTildes(link.absoluteString).replacingOccurrences(of: encodedPlaceholder, with: "~")
            return URL(string: string) ?? link
        }

        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: source, options: options)) ?? AttributedString(text)
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            var attributes: [NSAttributedString.Key: Any] = [.font: font(style.font, intent),
                                                             .foregroundColor: style.color]
            if let link = run.link.map({ restoringTildes($0) }),
               !webLinksOnly || ["http", "https"].contains(link.scheme?.lowercased()) {
                attributes[.link] = link
                attributes[.foregroundColor] = style.linkColor
                // A link colored like the text needs another mark.
                if style.linkColor == style.color {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            result.append(NSAttributedString(string: restoringTildes(String(parsed[run.range].characters)),
                                             attributes: attributes))
        }
        return result
    }

    private static func unusedPrivateCharacter(in text: String) -> String? {
        let used = Set(text.unicodeScalars)
        return (0xE000...0xF8FF).lazy.compactMap(Unicode.Scalar.init).first { !used.contains($0) }.map { String($0) }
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
