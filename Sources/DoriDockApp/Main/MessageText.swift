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
        var options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var tildes = text.unicodeScalars.contains("~") ? DroppedTildes(source: text) : nil
        options.appliesSourcePositionAttributes = tildes != nil
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        let result = NSMutableAttributedString()
        func append(_ string: String, _ attributes: [NSAttributedString.Key: Any]) {
            result.append(NSAttributedString(string: string, attributes: attributes))
        }
        var previous: [NSAttributedString.Key: Any] = [.font: style.font, .foregroundColor: style.color]
        var previousUnlinked = previous
        var previousStruck = false
        var previousIsCode = false
        // A combining mark at the start of a run takes the character before it out of the previous run.
        var carriedScalars = 0
        for run in parsed.runs {
            let intent = run.inlinePresentationIntent ?? []
            let unlinked: [NSAttributedString.Key: Any] = [.font: font(style.font, intent),
                                                           .foregroundColor: style.color]
            var attributes = unlinked
            if let link = run.link, !webLinksOnly || ["http", "https"].contains(link.scheme?.lowercased()) {
                attributes[.link] = link
                attributes[.foregroundColor] = style.linkColor
                // A link colored like the text needs another mark.
                if style.linkColor == style.color {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            var string = String(parsed[run.range].characters)
            let isVerbatim = !intent.isDisjoint(with: [.code, .inlineHTML])
            let startsInPrevious = carriedScalars > 0
            carriedScalars += parsed[run.range].unicodeScalars.count - string.unicodeScalars.count
            if let restored = tildes?.restore(in: string,
                                              at: startsInPrevious ? nil : run.markdownSourcePosition?.startColumn,
                                              isVerbatim: startsInPrevious ? previousIsCode : isVerbatim,
                                              closesStrike: previousStruck) {
                append(restored.titleEnd, previous)
                append(restored.closing, previousUnlinked)
                append(restored.opening, unlinked)
                string = restored.text
            }
            append(string, attributes)
            previous = attributes
            previousUnlinked = unlinked
            previousStruck = intent.contains(.strikethrough)
            previousIsCode = intent.contains(.code)
        }
        if let rest = tildes?.rest() {
            append(rest.titleEnd, previous)
            append(rest.closing, previousUnlinked)
        }
        return result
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
