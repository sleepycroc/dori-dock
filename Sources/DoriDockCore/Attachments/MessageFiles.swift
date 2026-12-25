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
    private static let maxBytes = Int(PATH_MAX)
    private static let maxFollowingWords = 8
    private static let maxLookups = 10
    private static let punctuation = ".,:;)]!?"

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
            let kind = AttachmentKind(path: path)
            counts[kind, default: 0] += 1
            result.append(.file(FileReference(path: path, kind: kind, index: counts[kind, default: 0])))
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
                let word = rest.prefix { !$0.isWhitespace }
                rest = rest[word.endIndex...].drop(while: \.isWhitespace)
                guard startsPath(word), word.utf8.count <= maxBytes else { continue }
                let candidates = pathCandidates(from: word, following: rest)
                for candidate in candidates {
                    guard let path = resolve(candidate) else { continue }
                    append(path, replacing: position..<candidate.endIndex)
                    rest = line[candidate.endIndex...].drop(while: \.isWhitespace)
                    break
                }
            }
        }
        if start < text.endIndex { result.append(.text(String(text[start...]))) }
        return result
    }

    private static func startsPath(_ word: Substring) -> Bool {
        word.hasPrefix("/") || word.hasPrefix("~/") || word.hasPrefix("file://")
    }

    private static func pathCandidates(from word: Substring, following: Substring) -> [Substring] {
        var ends = [word.endIndex]
        var rest = following
        var followedByPath = false
        for _ in 0..<maxFollowingWords {
            guard !rest.isEmpty else { break }
            if startsPath(rest) || wrappedPath(in: rest) != nil {
                followedByPath = true
                break
            }
            let next = rest.prefix { !$0.isWhitespace }
            guard word.base.utf8.distance(from: word.startIndex, to: next.endIndex) <= maxBytes else { break }
            ends.append(next.endIndex)
            rest = rest[next.endIndex...].drop(while: \.isWhitespace)
        }

        // Budget from shortest to longest so a long sentence cannot crowd out the file.
        // Reverse once to try the longest end and its literal punctuation first.
        var candidates: [Substring] = []
        for end in ends {
            var path = word.base[word.startIndex..<end]
            var variants = [path]
            while let last = path.last, punctuation.contains(last), variants.count < maxLookups {
                path.removeLast()
                variants.append(path)
            }
            // Between paths, treat a punctuated run of plain words as prose, but
            // retain filename components such as " (1).png" before the next path.
            if followedByPath, end != word.endIndex, variants.count > 1,
               path[word.endIndex...].allSatisfy({ $0.isWhitespace || $0.isLetter }) { break }
            guard candidates.count + variants.count <= maxLookups else { break }
            candidates.append(contentsOf: variants.reversed())
        }
        return candidates.reversed()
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
