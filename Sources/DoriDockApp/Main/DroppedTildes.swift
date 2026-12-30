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
    /// What to add to the parser's positions, which leave out any link definitions at the start.
    private let origin: Int
    private var openBrackets = 0
    private var decodedEntities: [String: [UInt8]] = [:]

    init(source text: String) {
        let read = Self.asParsed(text)
        source = Array(read.utf8)
        let markLength = source.starts(with: Self.byteOrderMark) ? Self.byteOrderMark.count : 0
        origin = source.dropFirst(markLength).first == UInt8(ascii: "[") ? Self.definitionsLength(in: read) : 0
        // The positions count a byte order mark at the start, but not the definitions after it.
        cursor = origin + markLength
    }

    /// The parser reads every line break as "\n" and NUL as U+FFFD, and counts its positions that way. This goes scalar
    /// by scalar because a combining mark after either would hide it from a string search.
    private static func asParsed(_ text: String) -> String {
        var read = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n" where previous == "\r": break
            case "\r": read.append("\n")
            case "\0": read.append("\u{FFFD}")
            default: read.append(scalar)
            }
            previous = scalar
        }
        return String(read)
    }

    /// Restores the tildes dropped since the last call and inside `text`, whose source starts at the 1-based `column`.
    /// Only the start is used, because the parser reports no end for merged text.
    mutating func restore(in text: String, at column: Int?, isVerbatim: Bool, closesStrike: Bool) -> Restored {
        // Text after a bare email address has column 0, which places nothing.
        let start = column.flatMap { $0 > 0 ? origin + $0 - 1 : nil }
        if let start, start > source.count {
            giveUp()
            return Restored(text: text)
        }
        var restored = skipGap(to: start ?? cursor ?? source.count, closesStrike: closesStrike)
        cursor = cursor ?? start
        // Code in a link title and the address of a bare link show as written, but the parser does not mark them.
        if let walked = walk(Array(text.utf8), isVerbatim: isVerbatim) ?? walk(Array(text.utf8), isVerbatim: true) {
            restored.opening += walked.opening
            restored.text = walked.text
        } else {
            restored.text = text
            giveUp()
        }
        return restored
    }

    /// Stops following the source until the next text with a position.
    private mutating func giveUp() {
        cursor = nil
        openBrackets = 0
    }

    /// The tildes dropped after all of the text.
    mutating func rest() -> Restored {
        var restored = skipGap(to: source.count, closesStrike: true)
        restored.closing += restored.opening
        restored.opening = ""
        return restored
    }

    /// Skips source that shows no text, up to `end`, which is at most the end of the source.
    private mutating func skipGap(to end: Int, closesStrike: Bool) -> Restored {
        var restored = Restored()
        let inTitle = openBrackets > 0
        var titleEnded = false
        var strikeClosed = !closesStrike
        while let index = cursor, index < end {
            let isTilde: Bool
            if let entity = entity(at: index), entity.decoded == [UInt8(ascii: "~")] {
                // The text before showed this tilde, but the walk matched it with a dropped one.
                isTilde = true
                cursor = index + entity.length
            } else {
                // The parser places a bare link one byte too early.
                isTilde = skipMark(at: index, limit: min(end + 1, source.count)) == UInt8(ascii: "~")
            }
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
            } else if !isVerbatim, let entity = entity(at: index), text[next...].starts(with: entity.decoded) {
                result.append(contentsOf: entity.decoded)
                next += entity.decoded.count
                index += entity.length
            } else if !isVerbatim, let entity = entity(at: index), entity.decoded.count == 1,
                      let mark = entity.decoded.first, mark == UInt8(ascii: "~") || Self.marks.contains(mark) {
                // The walk matched this character with an equal mark before it, which the parser dropped.
                if mark == UInt8(ascii: "~") { result.append(mark) }
                index += entity.length
            } else if source[index...].starts(with: Self.byteOrderMark),
                      !text[next...].starts(with: Self.byteOrderMark) {
                index += Self.byteOrderMark.count
            } else if byte == text[next] || byte == UInt8(ascii: "\n") && text[next] == UInt8(ascii: " ") {
                result.append(text[next])
                next += 1
                index += 1
            } else if byte == UInt8(ascii: "~") {
                if result.isEmpty, openBrackets == 0 { opening += "~" } else { result.append(byte) }
                index += 1
            } else if Self.marks.contains(byte) {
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

    /// Bytes other than "~" that the parser can drop from text.
    private static let marks = Array("*_[]!<>\\` \n".utf8)

    /// U+FEFF, which the parser drops from the start of each text.
    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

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
        guard source[index] == UInt8(ascii: "&") else { return nil }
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

    /// The length of the leading link definitions, such as "[docs]: https://example.com". The parser counts without
    /// them, so the column it gives to a marker after the source tells how much it left out.
    private static func definitionsLength(in source: String) -> Int {
        guard let last = parse(source + " *x*").runs.last,
              last.inlinePresentationIntent == .emphasized,
              let column = last.markdownSourcePosition?.startColumn else { return 0 }
        let length = source.utf8.count + 3 - column
        return (0...source.utf8.count).contains(length) ? length : 0
    }

    private static func plainText(_ markdown: String) -> [UInt8] {
        Array(String(parse(markdown).characters).utf8)
    }

    private static func parse(_ markdown: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        options.appliesSourcePositionAttributes = true
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }
}
