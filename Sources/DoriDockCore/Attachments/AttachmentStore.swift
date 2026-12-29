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
    let directory: URL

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
            var line = try JSONEncoder().encode(IndexEntry(path: destination.path, name: name))
            line.append(0x0A)
            try withIndex(appending: true) { try $0.write(contentsOf: line) }
            return destination
        } catch {
            try FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    struct IndexEntry: Codable {
        let path: String
        /// Entries written before names were recorded have none; the copy's own name is the closest known one.
        let name: String?
        var originalName: String { name ?? (path as NSString).lastPathComponent }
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

    func index() throws -> [IndexEntry] {
        let data: Data
        do {
            data = try withIndex(appending: false) { try $0.readToEnd() ?? Data() }
        } catch let error as POSIXError where error.code == .ENOENT {
            return []
        }
        let decoder = JSONDecoder()
        return try data.split(separator: 0x0A).map { try decoder.decode(IndexEntry.self, from: $0) }
    }

    /// The copies a message was sent with, from what dori-dock added to the owner's words. Copies from before the index
    /// are recorded only there.
    ///
    /// A typed message was stored with exactly what the owner typed, so rebuilding it is proof. A dictated one keeps
    /// the transcript from before the owner's edits, which can include typed paths. There, the proof is that the text
    /// names a folder that dori-dock created while sending this very message.
    func recordedCopies(of message: DockMessage) -> [String] {
        guard message.role == .owner else { return [] }
        switch message.source {
        case .text: return rebuiltCopies(of: message)
        case .voice: return (rebuiltCopies(of: message) + inlineCopies(in: message.text)).filter { wasCreated($0, for: message) }
        case .cli, .slack, .github: return []
        }
    }

    /// The copies without which `messageText` does not give the exact text of the message.
    private func rebuiltCopies(of message: DockMessage) -> [String] {
        guard let typed = message.rawInput else { return [] }
        let parts = typed.components(separatedBy: MessageDraft.marker)
        var paths: [String] = []
        if parts.count == 1 {
            let prefix = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            let added = prefix.isEmpty ? message.text[...] : message.text.dropFirst(prefix.count + 1)
            paths = added.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        } else {
            var rest = message.text.dropFirst(parts[0].count)
            for part in parts.dropFirst() {
                rest = rest.drop { $0 == " " }
                let closer = rest.first.flatMap { Self.closers[$0] }
                let token = closer.map { closer in rest.dropFirst().prefix { $0 != closer } } ?? rest.prefix { !$0.isWhitespace }
                paths.append(URL(string: String(token)).flatMap { $0.isFileURL ? $0.path : nil } ?? String(token))
                rest = rest[token.endIndex...].dropFirst((closer == nil ? 0 : 1) + (part.first?.isWhitespace == false ? 1 : 0))
                rest = rest.dropFirst(part.count)
            }
        }
        guard paths.allSatisfy({ copyFolder(of: $0) != nil }) else { return [] }
        let rebuilt = Self.messageText(typed: typed, attachments: paths.map { URL(fileURLWithPath: $0, isDirectory: false) })
        return rebuilt.utf8.elementsEqual(message.text.utf8) ? paths : []
    }

    /// The paths in a text that are written as `messageText` writes copies between words.
    private func inlineCopies(in text: String) -> [String] {
        text.ranges(of: directory.path + "/").compactMap { range in
            let before = text[..<range.lowerBound].last
            if let before, let closer = Self.closers[before] {
                let path = text[range.lowerBound...].prefix { $0 != closer }
                return path.endIndex < text.endIndex ? String(path) : nil
            }
            guard before?.isWhitespace != false else { return nil }
            let path = text[range.lowerBound...].prefix { !$0.isWhitespace }
            // At the start of a line, the first version wrote names with spaces unwrapped, so this one may go on.
            let mayContinue = text[path.endIndex...].first.map { !$0.isNewline } ?? false
            return before?.isNewline != false && mayContinue ? nil : String(path)
        }
    }

    /// Whether the folder of a copy was created while a message was being sent. The message's time is taken just
    /// before its copies are made, and the folder names are random, so an owner cannot have typed such a path.
    /// The upper limit leaves out folders that a restored backup created anew, long after the message.
    private func wasCreated(_ path: String, for message: DockMessage) -> Bool {
        var info = stat()
        guard let folder = copyFolder(of: path), lstat(directory.path + "/" + folder, &info) == 0 else { return false }
        let time = info.st_birthtimespec
        let created = Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
        return (0..<60).contains(created.timeIntervalSince(message.createdAt))
    }

    /// The `<UUID>` of a path spelled `<directory>/<UUID>/<name>`, as every copy is.
    private func copyFolder(of path: String) -> String? {
        let prefix = directory.path + "/"
        guard path.utf8.starts(with: prefix.utf8) else { return nil }
        let parts = path.utf8.dropFirst(prefix.utf8.count).split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        guard parts.count == 2, let folder = String(parts[0]), UUID(uuidString: folder) != nil,
              let name = String(parts[1]), !["", ".", ".."].contains(name) else { return nil }
        return folder
    }

    /// Whether what is at a recorded path now can still be that copy: a regular file that really is in the store,
    /// or nothing, when the copy is gone. Links and files that lead elsewhere are not copies.
    func holdsCopy(at path: String) -> Bool {
        guard let folder = copyFolder(of: path) else { return false }
        var info = stat()
        guard lstat(path, &info) == 0 else { return errno == ENOENT }
        guard info.st_mode & S_IFMT == S_IFREG, let root = realPath(directory.path) else { return false }
        return realPath(directory.path + "/" + folder) == root + "/" + folder
    }

    private func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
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

    /// What ends a path that `inlinePath` wrapped, by what starts it.
    private static let closers: [Character: Character] = ["<": ">", "\"": "\"", "'": "'", "`": "`"]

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
