import Foundation

public enum SpokenText {
    public static func sentences(_ markdown: String) -> [String] {
        var remaining = 600
        var result: [String] = []
        var fence: Substring?

        for line in markdown.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if let opening = fence {
                if text.hasPrefix(opening), text.allSatisfy({ $0 == opening.first }) {
                    fence = nil
                }
                continue
            }
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                fence = text.prefix { $0 == text.first }
                continue
            }
            guard !text.hasPrefix("|") else { continue }

            let cleaned = clean(text)
            for part in cleaned.split(separator: "\n") {
                var sentence = part.trimmingCharacters(in: .whitespaces)
                guard sentence.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                if let last = sentence.last, !".!?。".contains(last) {
                    sentence.append(".")
                }
                if sentence.count > remaining {
                    return result.isEmpty ? [String(sentence.prefix(remaining))] : result
                }
                result.append(sentence)
                remaining -= sentence.count + 1
                if remaining <= 0 { return result }
            }
        }
        return result
    }

    private static func clean(_ line: String) -> String {
        var text = line
        func replace(_ pattern: String, with replacement: String = "") {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }

        replace(#"^(?:>\s*|#{1,6}\s+|(?:[-*+]|\d+\.)\s+)+"#)
        replace(#"!\[[^\]]*\]\((?:[^()]|\([^()]*\))*\)"#, with: " ")
        replace(#"\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)"#, with: "$1")
        replace(#"(?i)<https?://[^>]*>|https?://[^\s<>]*[^\s<>.!?,;:。)]"#, with: " ")
        // Consume code spans before interpreting emphasis in the surrounding prose.
        replace(#"`+([^`]+)`+|\*+|~~|(?<![\p{L}\p{N}_])_+|_+(?![\p{L}\p{N}_])"#, with: "$1")
        text = String(text.map { character in
            let emoji = character.unicodeScalars.contains { scalar in
                scalar.properties.isEmojiPresentation || scalar == "\u{FE0F}"
                    || (scalar.properties.isEmoji && scalar.value > 127)
            }
            return emoji ? " " : character
        })
        replace(#"\s+"#, with: " ")
        replace(#" +(?=[.!?,。])"#)
        // Keep internal periods in filenames, versions and decimal numbers.
        replace(#"([!?。]+|\.+(?![\p{L}\p{N}_.]))"#, with: "$1\n")
        return text
    }
}
