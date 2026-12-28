import DoriDockCore
import SwiftUI

struct MessageContent: View {
    private final class Parsed {
        let text: String
        let resolvesFiles: Bool
        let segments: [MessageFiles.Segment]

        init(_ text: String, resolvesFiles: Bool) {
            self.text = text
            self.resolvesFiles = resolvesFiles
            segments = resolvesFiles ? MessageFiles.segments(in: text, home: NSHomeDirectory()) : [.text(text)]
        }
    }

    private static let cache: NSCache<NSString, Parsed> = {
        let cache = NSCache<NSString, Parsed>()
        cache.countLimit = 256
        return cache
    }()

    private let parsed: Parsed
    /// Owner messages stay in one Text because long pastes can create hundreds of costly selectable fields.
    private let splitParagraphs: Bool
    /// Untrusted external Slack requests render as plain text without markdown link spoofing.
    private let plainText: Bool

    init(message: DockMessage) {
        // Replies with non-ASCII text become expensive at much shorter lengths than ASCII.
        let bytes = message.text.utf8
        splitParagraphs = message.role != .owner && bytes.count >= 768
            && (bytes.count >= 4096 || bytes.contains(where: { $0 >= 128 }))
        plainText = message.role == .requester
        // Slack text cannot designate files on the owner's Mac.
        let resolvesFiles = message.source != .slack
        let key = message.id as NSString
        if let cached = Self.cache.object(forKey: key),
           cached.text == message.text,
           cached.resolvesFiles == resolvesFiles {
            parsed = cached
        } else {
            parsed = Parsed(message.text, resolvesFiles: resolvesFiles)
            Self.cache.setObject(parsed, forKey: key)
        }
    }

    var body: some View {
        if parsed.segments.count == 1, case .text(let text) = parsed.segments.first {
            let styled = formatted(text)
            if splitParagraphs, styled.characters.contains(where: \.isNewline) {
                let lines = styled.characters.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                    .map { AttributedString(styled[$0.startIndex..<$0.endIndex]) }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { index in
                        let line = lines[index]
                        if line.characters.isEmpty {
                            Text(" ").hidden().frame(width: 0)
                        } else {
                            Text(line).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                Text(styled)
            }
        } else {
            InlineLayout {
                ForEach(parsed.segments.indices, id: \.self) { index in
                    switch parsed.segments[index] {
                    case .file(let file):
                        FileToken(file: file)
                    case .text(let text):
                        words(in: formatted(text))
                    }
                }
            }
        }
    }

    private func formatted(_ text: String) -> AttributedString {
        plainText ? AttributedString(text) : markdown(text)
    }

    private func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    // Split after styling so emphasis and links can span several words.
    private func words(in text: AttributedString) -> some View {
        let parts = text.characters.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return ForEach(parts.indices, id: \.self) { line in
            if line > 0 {
                Text(" ").hidden().frame(width: 0).layoutValue(key: LineBreak.self, value: true)
            }
            let words = parts[line].split(separator: " ", omittingEmptySubsequences: false)
            ForEach(words.indices, id: \.self) { index in
                let word = words[index]
                let end = word.endIndex
                let upper = end == parts[line].endIndex ? end : text.characters.index(after: end)
                Text(AttributedString(text[word.startIndex..<upper]))
            }
        }
    }
}

private enum LineBreak: LayoutValueKey {
    static let defaultValue = false
}

private struct InlineLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = layout(subviews, width: bounds.width).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func layout(_ views: Subviews, width: CGFloat) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        var used: CGFloat = 0
        for view in views {
            let size = view.sizeThatFits(.init(width: width.isFinite ? width : nil, height: nil))
            if view[LineBreak.self] || (x > 0 && x + size.width > width) {
                y += height
                x = 0
                height = 0
            }
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            x += size.width
            used = max(used, x)
            height = max(height, size.height)
        }
        return (CGSize(width: used, height: y + height), frames)
    }
}
