import Foundation
import UniformTypeIdentifiers

public enum AttachmentKind: String, Sendable {
    case image, video, file

    public init(path: String) {
        guard let type = UTType(filenameExtension: (path as NSString).pathExtension) else {
            self = .file
            return
        }
        if type.conforms(to: .image) {
            self = .image
        } else if type.conforms(to: .movie) || type.conforms(to: .video) {
            self = .video
        } else {
            self = .file
        }
    }
}

public struct FileReference: Equatable, Sendable {
    public let path: String
    public let kind: AttachmentKind
    public let index: Int
    public var token: String { "[\(kind.rawValue)\(index)]" }
}

public enum MessageFiles {
    public enum Segment: Equatable, Sendable {
        case text(String)
        case file(FileReference)
    }

    public static func isRegularFile(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path, isDirectory: false)
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }

    public static func segments(
        in text: String, home: String, fileExists: (String) -> Bool = isRegularFile
    ) -> [Segment] {
        guard text.contains("/") else { return [.text(text)] }
        var result: [Segment] = []
        var counts: [AttachmentKind: Int] = [:]
        var start = text.startIndex

        func resolve(_ candidate: Substring) -> String? {
            let path: String
            if candidate.hasPrefix("file://") {
                guard let url = URL(string: String(candidate)), url.isFileURL,
                      ["", "localhost"].contains(url.host ?? ""), url.query == nil, url.fragment == nil
                else { return nil }
                path = url.path
            } else if candidate.hasPrefix("/") || candidate.hasPrefix("~/") {
                path = PathExpansion.expand(String(candidate), home: home)
            } else {
                return nil
            }
            guard path.hasPrefix("/"), !path.utf8.contains(0), fileExists(path) else { return nil }
            return path
        }

        func append(_ path: String, replacing range: Range<String.Index>) {
            if start < range.lowerBound { result.append(.text(String(text[start..<range.lowerBound]))) }
            let kind = AttachmentKind(path: path)
            counts[kind, default: 0] += 1
            result.append(.file(FileReference(path: path, kind: kind, index: counts[kind, default: 0])))
            start = range.upperBound
        }

        for line in text.split(whereSeparator: \.isNewline) {
            var words = line.split(whereSeparator: \.isWhitespace)[...]
            while let word = words.first {
                let candidates = words
                words.removeFirst()
                let position = word.startIndex
                let rest = line[position...]
                if let wrapped = wrappedPath(in: rest), let path = resolve(wrapped.path) {
                    append(path, replacing: position..<wrapped.end)
                    words = words.drop { $0.startIndex < wrapped.end }
                    continue
                }
                guard startsPath(word) else { continue }
                // A new path starts a separate search. Probe each word end at most once.
                while let next = words.first, !startsPath(next) {
                    if let wrapped = wrappedPath(in: line[next.startIndex...]), startsPath(wrapped.path) { break }
                    words.removeFirst()
                }
                for last in candidates[..<words.startIndex].reversed() {
                    let trimmed = strippingPunctuation(line[position..<last.endIndex])
                    if let path = resolve(trimmed) {
                        append(path, replacing: position..<trimmed.endIndex)
                        break
                    }
                }
            }
        }
        if start < text.endIndex { result.append(.text(String(text[start...]))) }
        return result
    }

    private static func startsPath(_ word: Substring) -> Bool {
        word.hasPrefix("/") || word.hasPrefix("~/") || word.hasPrefix("file://")
    }

    private static func strippingPunctuation(_ input: Substring) -> Substring {
        var path = input
        while let last = path.last, ".,:;)]!?".contains(last) {
            if last == ")", path.contains("(") { break }
            if last == "]", path.contains("[") { break }
            path.removeLast()
        }
        return path
    }

    private static func wrappedPath(in input: Substring) -> (path: Substring, end: String.Index)? {
        let delimiters: [Character: Character] = ["`": "`", "\"": "\"", "'": "'", "<": ">", "(": ")"]
        var rest = input
        if rest.hasPrefix("[") || rest.hasPrefix("![") {
            guard let label = rest.firstIndex(of: "]") else { return nil }
            rest = rest[rest.index(after: label)...]
            guard rest.first == "(" else { return nil }
        }
        guard let first = rest.first, let close = delimiters[first] else { return nil }
        rest = rest.dropFirst()
        var depth = 1
        for index in rest.indices {
            if first == "(", rest[index] == "(" { depth += 1 }
            if rest[index] == close { depth -= 1 }
            if depth == 0 { return (rest[..<index], rest.index(after: index)) }
        }
        return nil
    }
}
