import Darwin
import Foundation

/// A token and its undo record share ownership. A normal file URL never grants deletion rights.
public final class PastedImage: Equatable, Sendable {
    public let url: URL

    fileprivate init(_ png: Data) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("dori-dock-pasted")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(UUID().uuidString + ".png")
        try png.write(to: url, options: .atomic)
    }

    public static func == (lhs: PastedImage, rhs: PastedImage) -> Bool { lhs === rhs }

    deinit {
        // A deleted token can outlive its draft in undo history until the editor resets.
        try? FileManager.default.removeItem(at: url)
    }
}

public enum PendingAttachment: Equatable, Sendable {
    case file(URL)
    case image(Data)
    case pasted(PastedImage)

    public static func pastedImage(_ png: Data) throws -> PendingAttachment {
        .pasted(try PastedImage(png))
    }

    public var fileURL: URL? {
        switch self {
        case .file(let url): url
        case .pasted(let image): image.url
        case .image: nil
        }
    }

    public var name: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .pasted(let image): image.url.lastPathComponent
        case .image: "pasted-image.png"
        }
    }
}

public struct AttachmentStore: Sendable {
    private let directory: URL

    public init(paths: DockPaths, profileId: String) throws {
        guard !["", ".", ".."].contains(profileId), !profileId.contains("/"), !profileId.utf8.contains(0) else {
            throw ThreadStoreError.invalidProfileId
        }
        directory = paths.attachmentsDirectory(profileId).absoluteURL
    }

    public func importFile(at source: URL) throws -> URL {
        guard source.isFileURL, MessageFiles.isRegularFile(source.path) else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey: source])
        }
        let name = source.lastPathComponent
        return try save(name: name.isEmpty ? "attachment" : name) { destination in
            try FileManager.default.copyItem(at: source, to: destination)
        }
    }

    public func importImageData(_ data: Data, suggestedName: String) throws -> URL {
        let name = (suggestedName as NSString).lastPathComponent
        return try save(name: name.lowercased().hasSuffix(".png") ? name : "pasted-image.png") {
            try data.write(to: $0, options: .atomic)
        }
    }

    private func save(name: String, write: (URL) throws -> Void) throws -> URL {
        // Only rename the copy. Delimiters in the original name can terminate a wrapped path early.
        let unsafe = CharacterSet(charactersIn: "<>\"'`").union(.newlines).union(.controlCharacters)
        let copyName = name.components(separatedBy: unsafe).joined(separator: "_")
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let destination = folder.appendingPathComponent(copyName, isDirectory: false)
        do {
            try write(destination)
            var line = try JSONEncoder().encode(IndexEntry(path: destination.path))
            line.append(0x0A)
            try withIndex(appending: true) { try $0.write(contentsOf: line) }
            return destination
        } catch {
            try FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private struct IndexEntry: Codable {
        let path: String
    }

    private func withIndex<Result>(appending: Bool, body: (FileHandle) throws -> Result) throws -> Result {
        let file = directory.appendingPathComponent(".index.jsonl")
        let mode = appending ? O_WRONLY | O_APPEND | O_CREAT : O_RDONLY
        let fd = open(file.path, mode | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, appending ? LOCK_EX : LOCK_SH) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { flock(fd, LOCK_UN) }
        return try body(FileHandle(fileDescriptor: fd, closeOnDealloc: false))
    }

    func indexedPaths() throws -> Set<String> {
        let data: Data
        do {
            data = try withIndex(appending: false) { try $0.readToEnd() ?? Data() }
        } catch let error as POSIXError where error.code == .ENOENT {
            return []
        }
        let decoder = JSONDecoder()
        return try Set(data.split(separator: 0x0A).map { try decoder.decode(IndexEntry.self, from: $0).path })
    }

    // Once delivery succeeds the receiver owns a reference, even if recording history later fails.
    func withCopies<Result>(_ attachments: [PendingAttachment], deliver: ([URL]) throws -> Result) throws -> Result {
        var copies: [URL] = []
        do {
            for attachment in attachments {
                switch attachment {
                case .file(let source): copies.append(try importFile(at: source))
                case .pasted(let image): copies.append(try importFile(at: image.url))
                case .image(let data): copies.append(try importImageData(data, suggestedName: attachment.name))
                }
            }
            return try deliver(copies)
        } catch {
            var cleanupError: Error?
            for copy in copies {
                do { try FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
                catch { cleanupError = error }
            }
            throw cleanupError ?? error
        }
    }

    static func inlinePath(_ copy: URL) -> String {
        let path = copy.absoluteURL.path
        guard path.contains(where: \.isWhitespace) else { return path }
        // The data directory can contain delimiters even when the copy name is safe.
        if !path.contains(">") { return "<\(path)>" }
        for quote in ["\"", "'", "`"] where !path.contains(quote) {
            return quote + path + quote
        }
        return URL(fileURLWithPath: path, isDirectory: false).absoluteString
    }

    public static func messageText(typed: String, attachments: [URL]) -> String {
        let parts = typed.components(separatedBy: MessageDraft.marker)
        guard parts.count > 1 else {
            // Preserve the original contract for callers without inline markers.
            let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            return ((text.isEmpty ? [] : [text]) + attachments.map(\.absoluteURL.path)).joined(separator: "\n")
        }
        var result = parts[0]
        for (index, part) in parts.dropFirst().enumerated() {
            if attachments.indices.contains(index) {
                if result.last?.isWhitespace == false { result += " " }
                result += inlinePath(attachments[index])
                if part.first?.isWhitespace == false { result += " " }
            }
            result += part
        }
        return result
    }
}
