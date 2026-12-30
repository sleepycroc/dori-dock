import Foundation

/// Finds the tildes the Markdown parser drops. It takes text between tildes for strikethrough, and escaping them would
/// change how emphasis next to a tilde parses. So the original is parsed, and this walks it along with the parsed text
/// to put the dropped tildes back.
struct DroppedTildes {
    /// Dropped tildes and the parsed text they belong around.
    struct Restored {
        /// Tildes at the end of the previous link title.
        var titleEnd = ""
        /// Tildes that close the previous text.
        var closing = ""
        /// Tildes that open this text.
        var opening = ""
        var text = ""
    }

    private let source: [UInt8]
    /// The source offset after the text seen so far, or nil after text the walk could not follow.
    private var cursor: Int?
    /// The parser counts positions from here, after any link definitions.
    private let origin: Int
    private var openBrackets = 0
    private var decodedEntities: [String: [UInt8]] = [:]

    init(source text: String) {
        // The parser reads every line break as "\n" and counts its positions that way.
        source = Array(text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").utf8)
        origin = Self.definitionsEnd(in: source)
        cursor = origin
    }

    /// Restores the tildes dropped since the last call and inside `text`, whose source starts at the 1-based `column`.
    /// Only the start is used, because the parser reports no end for merged text.
    mutating func restore(in text: String, at column: Int?, isVerbatim: Bool, closesStrike: Bool) -> Restored {
        // Text after a bare email address has column 0, which places nothing.
        let start = column.flatMap { $0 > 0 ? origin + $0 - 1 : nil }
        var restored = skipGap(to: start ?? cursor ?? source.count, closesStrike: closesStrike)
        cursor = cursor ?? start
        // Code in a link title and the address of a bare link show as written, but the parser does not mark them.
        if let walked = walk(Array(text.utf8), isVerbatim: isVerbatim) ?? walk(Array(text.utf8), isVerbatim: true) {
            restored.opening += walked.opening
            restored.text = walked.text
        } else {
            restored.text = text
            cursor = nil
            openBrackets = 0
        }
        return restored
    }

    /// The tildes dropped after all of the text.
    mutating func rest() -> Restored {
        var restored = skipGap(to: source.count, closesStrike: true)
        restored.closing += restored.opening
        restored.opening = ""
        return restored
    }

    /// Skips source that shows no text, up to `end`.
    private mutating func skipGap(to end: Int, closesStrike: Bool) -> Restored {
        var restored = Restored()
        let inTitle = openBrackets > 0
        var titleEnded = false
        var strikeClosed = !closesStrike
        while let index = cursor, index < end {
            // The parser places a bare link one byte too early.
            let isTilde = skipMark(at: index, limit: min(end + 1, source.count)) == UInt8(ascii: "~")
            if inTitle, openBrackets == 0 { titleEnded = true }
            if !isTilde {
                if !restored.closing.isEmpty { strikeClosed = true }
            } else if inTitle, !titleEnded {
                restored.titleEnd += "~"
            } else if !strikeClosed {
                restored.closing += "~"
            } else {
                restored.opening += "~"
            }
        }
        return restored
    }

    /// Matches `text` with the source from the cursor on, or returns nil when they differ in more than markup.
    private mutating func walk(_ text: [UInt8], isVerbatim: Bool) -> (opening: String, text: String)? {
        guard var index = cursor else { return nil }
        let start = (index, openBrackets)
        var isMatched = false
        defer {
            if !isMatched { (cursor, openBrackets) = start }
        }
        var opening = ""
        var result: [UInt8] = []
        result.reserveCapacity(text.count)
        var isVerbatim = isVerbatim
        var next = 0
        while next < text.count {
            guard index < source.count else { return nil }
            let byte = source[index]
            if !isVerbatim, byte == UInt8(ascii: "\\"), index + 1 < source.count, source[index + 1] == text[next],
               Self.isPunctuation(text[next]) {
                result.append(text[next])
                next += 1
                index += 2
            } else if !isVerbatim, byte == UInt8(ascii: "&"), let entity = entity(at: index),
                      text[next...].starts(with: entity.decoded) {
                result.append(contentsOf: entity.decoded)
                next += entity.decoded.count
                index += entity.length
            } else if byte == text[next] || byte == UInt8(ascii: "\n") && text[next] == UInt8(ascii: " ") {
                result.append(text[next])
                next += 1
                index += 1
            } else if byte == UInt8(ascii: "~") {
                if result.isEmpty, openBrackets == 0 { opening += "~" } else { result.append(byte) }
                index += 1
            } else if "*_[]!<>\\` \n".utf8.contains(byte) {
                cursor = index
                _ = skipMark(at: index, limit: source.count)
                index = cursor ?? source.count
                if byte == UInt8(ascii: "`") {
                    while index < source.count, source[index] == byte { index += 1 }
                    isVerbatim.toggle()
                }
                // An image without a title shows as one stand-in character.
                if byte == UInt8(ascii: "]"), text[next...].starts(with: "\u{FFFC}".utf8) {
                    result.append(contentsOf: "\u{FFFC}".utf8)
                    next += 3
                }
            } else {
                return nil
            }
        }
        cursor = index
        isMatched = true
        return (opening, String(decoding: result, as: UTF8.self))
    }

    /// Moves the cursor past the mark at `index`, and past the target of a link that the mark closes.
    private mutating func skipMark(at index: Int, limit: Int) -> UInt8 {
        cursor = index + 1
        if source[index] == UInt8(ascii: "[") {
            openBrackets += 1
        } else if source[index] == UInt8(ascii: "]") {
            openBrackets = max(0, openBrackets - 1)
            if let end = targetEnd(from: index + 1, limit: limit) { cursor = end }
        }
        return source[index]
    }

    /// The end of the "(address "title")" or "[label]" at `start`.
    private func targetEnd(from start: Int, limit: Int) -> Int? {
        var index = start + 1
        /// Moves past the first byte that `isEnd` accepts, or returns false. A backslash hides the byte after it.
        func skip(past isEnd: (UInt8) -> Bool) -> Bool {
            while index < limit {
                let byte = source[index]
                index += byte == UInt8(ascii: "\\") ? 2 : 1
                if isEnd(byte) { return true }
            }
            return false
        }
        func skipSpace() {
            while index < limit, Self.isSpace(source[index]) { index += 1 }
        }

        guard start < limit else { return nil }
        if source[start] == UInt8(ascii: "[") { return skip { $0 == UInt8(ascii: "]") } ? index : nil }
        guard source[start] == UInt8(ascii: "(") else { return nil }
        skipSpace()
        guard index < limit else { return nil }
        if source[index] == UInt8(ascii: "<") {
            guard skip(past: { $0 == UInt8(ascii: ">") }) else { return nil }
        } else {
            var depth = 0
            guard skip(past: {
                if $0 == UInt8(ascii: "(") { depth += 1 }
                if $0 == UInt8(ascii: ")") { depth -= 1 }
                return depth < 0 || Self.isSpace($0)
            }) else { return nil }
            index -= 1
        }
        skipSpace()
        if index < limit, "\"'(".utf8.contains(source[index]) {
            let close = source[index] == UInt8(ascii: "(") ? UInt8(ascii: ")") : source[index]
            index += 1
            guard skip(past: { $0 == close }) else { return nil }
            skipSpace()
        }
        return index < limit && source[index] == UInt8(ascii: ")") ? index + 1 : nil
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: " ") || (0x09...0x0D).contains(byte)
    }

    /// The text shown for the entity, such as "&amp;", at `index`.
    private mutating func entity(at index: Int) -> (decoded: [UInt8], length: Int)? {
        let name = source[(index + 1)...].prefix(40).prefix { $0 == UInt8(ascii: "#") || Self.isAlphanumeric($0) }
        let end = name.endIndex
        guard !name.isEmpty, end < source.count, source[end] == UInt8(ascii: ";") else { return nil }
        let entity = String(decoding: source[index...end], as: UTF8.self)
        let decoded = decodedEntities[entity] ?? Self.plainText(entity)
        decodedEntities[entity] = decoded
        return (decoded, end + 1 - index)
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        default: false
        }
    }

    private static func isPunctuation(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x21...0x2F, 0x3A...0x40, 0x5B...0x60, 0x7B...0x7E: true
        default: false
        }
    }

    /// The end of the leading lines that only define links, such as "[docs]: https://example.com".
    private static func definitionsEnd(in source: [UInt8]) -> Int {
        var end = 0
        while source[end...].first(where: { $0 != UInt8(ascii: " ") }) == UInt8(ascii: "["),
              let lineEnd = source[end...].firstIndex(of: UInt8(ascii: "\n")),
              plainText(String(decoding: source[end...lineEnd], as: UTF8.self)).isEmpty {
            end = lineEnd + 1
        }
        return end
    }

    private static func plainText(_ markdown: String) -> [UInt8] {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Array(String((try? AttributedString(markdown: markdown, options: options))?.characters
                ?? AttributedString(markdown).characters).utf8)
    }
}
