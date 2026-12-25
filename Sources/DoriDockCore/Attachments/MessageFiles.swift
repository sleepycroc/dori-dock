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

    public struct Numbering {
        private var counts: [AttachmentKind: Int] = [:]

        public init() {}

        public mutating func next(path: String) -> FileReference {
            let kind = AttachmentKind(path: path)
            counts[kind, default: 0] += 1
            return FileReference(path: path, kind: kind, index: counts[kind, default: 0])
        }
    }
}

public enum MessageFiles {
    private static let maxBytes = 1024
    private static let maxFollowingWords = 8
    private static let maxRemovals = 3
    static let punctuation = ".,:;!?)]'\""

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
        segments(in: text, home: home, exactCopy: { _ in nil }, fileExists: fileExists)
    }

    static func segments(
        in text: String, home: String, exactCopy: (Substring) -> String?, fileExists: (String) -> Bool
    ) -> [Segment] {
        guard text.contains("/") else { return [.text(text)] }
        var result: [Segment] = []
        var numbering = FileReference.Numbering()
        var start = text.startIndex

        func resolve(_ candidate: Substring) -> String? {
            guard candidate.utf8.count <= maxBytes else { return nil }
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
            guard path.utf8.count <= maxBytes, path.hasPrefix("/"), !path.utf8.contains(0),
                  fileExists(path) else { return nil }
            return path
        }

        func append(_ path: String, replacing range: Range<String.Index>) {
            if start < range.lowerBound { result.append(.text(String(text[start..<range.lowerBound]))) }
            result.append(.file(numbering.next(path: path)))
            start = range.upperBound
        }

        for line in text.split(whereSeparator: \.isNewline) {
            var rest = line.drop(while: \.isWhitespace)
            while !rest.isEmpty {
                let position = rest.startIndex
                if let wrapped = wrappedPath(in: rest), let path = resolve(wrapped.path) {
                    append(path, replacing: position..<wrapped.end)
                    rest = rest[wrapped.end...].drop(while: \.isWhitespace)
                    continue
                }
                if let path = exactCopy(rest) {
                    let end = rest.index(position, offsetBy: path.count)
                    append(path, replacing: position..<end)
                    rest = rest[end...].drop(while: \.isWhitespace)
                    continue
                }
                let word = rest.prefix { !$0.isWhitespace }
                rest = rest[word.endIndex...].drop(while: \.isWhitespace)
                guard startsPath(word), word.utf8.count <= maxBytes else { continue }
                if let match = longestPath(from: word, following: rest, resolve: resolve) {
                    append(match.path, replacing: position..<match.end)
                    rest = line[match.end...].drop(while: \.isWhitespace)
                }
            }
        }
        if start < text.endIndex { result.append(.text(String(text[start...]))) }
        return result
    }

    private static func startsPath(_ word: Substring) -> Bool {
        word.hasPrefix("/") || word.hasPrefix("~/") || word.hasPrefix("file://")
    }

    private static func longestPath(
        from word: Substring, following: Substring, resolve: (Substring) -> String?
    ) -> (path: String, end: String.Index)? {
        var ends = [word.endIndex]
        var rest = following
        for _ in 0..<maxFollowingWords {
            guard !rest.isEmpty, !startsPath(rest), wrappedPath(in: rest) == nil else { break }
            let next = rest.prefix { !$0.isWhitespace }
            guard word.base.utf8.distance(from: word.startIndex, to: next.endIndex) <= maxBytes else { break }
            ends.append(next.endIndex)
            rest = rest[next.endIndex...].drop(while: \.isWhitespace)
        }

        for end in ends.reversed() {
            var candidate = word.base[word.startIndex..<end]
            if let path = resolve(candidate) { return (path, end) }
            for _ in 0..<maxRemovals {
                guard let last = candidate.last, punctuation.contains(last) else { break }
                candidate.removeLast()
                if let path = resolve(candidate) { return (path, candidate.endIndex) }
            }
        }
        return nil
    }

    private static func wrappedPath(in input: Substring) -> (path: Substring, end: String.Index)? {
        let delimiters: [Character: Character] = ["`": "`", "\"": "\"", "'": "'", "<": ">", "(": ")"]
        var rest = input
        if rest.hasPrefix("[") || rest.hasPrefix("![") {
            guard let label = rest.prefix(maxBytes).firstIndex(of: "]") else { return nil }
            rest = rest[rest.index(after: label)...]
            guard rest.first == "(" else { return nil }
        }
        guard let first = rest.first, let close = delimiters[first] else { return nil }
        rest = rest.dropFirst()
        guard startsPath(rest) else { return nil }
        var depth = 1
        for index in rest.indices {
            guard rest.utf8.distance(from: rest.startIndex, to: index) <= maxBytes else { return nil }
            if first == "(", rest[index] == "(" { depth += 1 }
            if rest[index] == close { depth -= 1 }
            if depth == 0 { return (rest[..<index], rest.index(after: index)) }
        }
        return nil
    }
}
