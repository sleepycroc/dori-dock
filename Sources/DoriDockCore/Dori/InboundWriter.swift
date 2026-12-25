import Darwin
import Foundation

public enum InboundError: Error {
    case invalidIdentifier(String)
    case invalidOwnerMessage
    case openFailed(Int32)
    case lockFailed(Int32)
}

public struct InboundLine: Sendable {
    public let doriId: String
    private let message: DockMessage
    private let lane: LaneLink?
    private let skillText: String

    public init(doriId: String, message: DockMessage, lane: LaneLink? = nil, typed: String? = nil) {
        self.doriId = doriId
        self.message = message
        self.lane = lane
        // Only typed words can request a skill, even when a token splits a word.
        skillText = typed?.replacingOccurrences(of: MessageDraft.marker, with: "") ?? message.text
    }

    private var skill: Substring? {
        let words = skillText.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        return [words.last, words.first].compactMap { $0 }.first { $0 == "wis" || $0 == "wym" }
    }

    /// After the JSON string, reopen= precedes skill=, and only the first or last word can name a skill; the last one wins.
    public func encoded() throws -> String {
        guard message.role == .owner else { throw InboundError.invalidOwnerMessage }
        let reopen = lane?.laneStatus == "closed" ? lane?.laneKey : nil
        for id in [doriId, message.threadId, reopen].compactMap({ $0 }) {
            guard id.wholeMatch(of: /[A-Za-z0-9_-][A-Za-z0-9_.-]*/) != nil else {
                throw InboundError.invalidIdentifier(id)
            }
        }
        let json = String(decoding: try JSONEncoder().encode(message.text), as: UTF8.self)
        var suffix = reopen.map { " reopen=\($0)" } ?? ""
        if let skill { suffix += " skill=\(skill)" }
        return "INBOUND dock \(doriId) \(message.threadId) \(message.createdAt.ISO8601Format()) owner \(json)\(suffix)"
    }
}

public struct InboundWriter: Sendable {
    private let paths: DockPaths

    public init(paths: DockPaths) {
        self.paths = paths
    }

    public func append(_ line: InboundLine) throws {
        let bytes = try Data((line.encoded() + "\n").utf8)
        let file = paths.inboundFile(line.doriId)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw InboundError.openFailed(errno) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw InboundError.lockFailed(errno) }
        defer { flock(fd, LOCK_UN) }
        try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: bytes)
    }
}
