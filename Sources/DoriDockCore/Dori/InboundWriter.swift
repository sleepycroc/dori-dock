import Darwin
import Foundation

public enum InboundError: Error {
    case invalidIdentifier(String)
    case invalidOwnerMessage
    case openFailed(Int32)
    case lockFailed(Int32)
}

private struct EventPayload<Facts: Encodable>: Encodable {
    struct Rule: Encodable {
        let id, name, action, does: String
    }
    struct Content: Encodable {
        let title: String
        let untrusted = true
    }
    let rule: Rule
    let facts: Facts
    let content: Content
}

public struct InboundLine: Sendable {
    public let doriId: String
    private let message: DockMessage
    private let lane: LaneLink?
    private let skillText: String
    private let needsTitle: Bool
    private let slack: (user: String, channel: String)?
    private var command: SlackOwnerCommand?
    private var event: String?

    init<Facts: Encodable>(doriId: String, message: DockMessage, event: SourceEvent,
                           rule: DockRule, facts: Facts) throws {
        self.init(doriId: doriId, message: message)
        guard message.role == .dori, message.source.rawValue == event.source.rawValue else {
            throw InboundError.invalidOwnerMessage
        }
        let payload = EventPayload(
            rule: .init(id: rule.id, name: rule.name, action: rule.action.rawValue, does: rule.does),
            facts: facts, content: .init(title: String(SlackContent.redacted(event.text).prefix(300)))
        )
        let encoder = JSONEncoder()
        let object = String(decoding: try encoder.encode(payload), as: UTF8.self)
        let json = String(decoding: try encoder.encode(object), as: UTF8.self)
        func tag(_ value: String) -> String {
            value.utf8.map { byte in
                switch byte {
                case 48...57, 65...90, 97...122, 35, 45, 46, 47, 95: String(UnicodeScalar(byte))
                default: String(format: "%%%02X", byte)
                }
            }.joined()
        }
        self.event = "\(json) source=\(tag(event.source.rawValue)) rule=\(tag(rule.id))"
            + " origin=\(tag(event.container))#\(tag(event.item)) from=\(tag(event.senderId))"
    }

    init(doriId: String, message: DockMessage, command: SlackOwnerCommand, lane: LaneLink?, needsTitle: Bool) {
        self.init(doriId: doriId, message: message, lane: lane, needsTitle: needsTitle)
        self.command = command
    }

    public init(
        doriId: String, message: DockMessage, lane: LaneLink? = nil, typed: String? = nil, needsTitle: Bool = false
    ) {
        self.doriId = doriId
        self.message = message
        self.lane = lane
        self.needsTitle = needsTitle
        slack = nil
        // Only typed words can request a skill, even when a token splits a word.
        skillText = typed?.replacingOccurrences(of: MessageDraft.marker, with: "") ?? message.text
    }

    public init(doriId: String, message: DockMessage, slackUser: String, channel: String) {
        self.doriId = doriId
        self.message = message
        slack = (slackUser, channel)
        lane = nil
        needsTitle = false
        skillText = ""
    }

    private var skill: Substring? {
        let words = skillText.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "_" }
        return [words.last, words.first].compactMap { $0 }.first { $0 == "wis" || $0 == "wym" }
    }

    /// Optional tags follow the JSON string in order: reopen=, skill=, then title=missing.
    /// Only the first or last word can name a skill; the last one wins.
    public func encoded() throws -> String {
        let reopen = lane?.laneStatus == "closed" ? lane?.laneKey : nil
        for id in [doriId, message.threadId, reopen].compactMap({ $0 }) {
            guard id.wholeMatch(of: /[A-Za-z0-9_-][A-Za-z0-9_.-]*/) != nil else {
                throw InboundError.invalidIdentifier(id)
            }
        }
        let prefix = "INBOUND dock \(doriId) \(message.threadId) \(message.createdAt.ISO8601Format())"
        if let event { return "\(prefix) event \(event)" }
        let json = String(decoding: try JSONEncoder().encode(message.text), as: UTF8.self)
        if let slack {
            guard message.role == .requester, message.source == .slack else { throw InboundError.invalidOwnerMessage }
            guard SlackRequestPolicy.isRequesterID(slack.user) else { throw InboundError.invalidIdentifier(slack.user) }
            guard slack.channel.wholeMatch(of: /[CDG][A-Z0-9]+/) != nil else {
                throw InboundError.invalidIdentifier(slack.channel)
            }
            let suffix = message.slackVia == .followUp ? " via=follow-up" : ""
            return "\(prefix) slack \(json) from=\(slack.user) channel=\(slack.channel)\(suffix)"
        }
        guard message.role == .owner else { throw InboundError.invalidOwnerMessage }
        if message.source == .slack {
            guard let command, message.slackVia == .ownerCommand, message.id == command.messageID,
                  message.slackAuthor?.userId == command.author, message.text == command.text else {
                throw InboundError.invalidOwnerMessage
            }
        }
        var suffix = reopen.map { " reopen=\($0)" } ?? ""
        if let skill { suffix += " skill=\(skill)" }
        if needsTitle { suffix += " title=missing" }
        return "\(prefix) owner \(json)\(suffix)"
    }
}

public struct InboundWriter: Sendable {
    private let paths: DockPaths

    public init(paths: DockPaths) {
        self.paths = paths
    }

    public func append(_ line: InboundLine) throws {
        try append(line, beforeWrite: nil)
    }

    func append(_ line: InboundLine, beforeWrite: ((UInt64, Data) throws -> Void)?) throws {
        let bytes = try Data((line.encoded() + "\n").utf8)
        try withLog(line.doriId, mode: O_WRONLY) { handle in
            try beforeWrite?(handle.seekToEnd(), bytes)
            try handle.write(contentsOf: bytes)
        }
    }

    func recover(_ append: SendJournal.Append, profileId: String, move: (UInt64) throws -> Void) throws {
        try withLog(profileId, mode: O_RDWR) { handle in
            try handle.seek(toOffset: append.offset)
            let previous = try handle.read(upToCount: append.bytes.count) ?? Data()
            if previous == append.bytes { return }
            if append.bytes.starts(with: previous) {
                try handle.write(contentsOf: append.bytes.dropFirst(previous.count))
            } else {
                // Another writer used the original offset before recovery acquired the log.
                try move(handle.seekToEnd())
                try handle.write(contentsOf: append.bytes)
            }
        }
    }

    private func withLog(_ id: String, mode: Int32, body: (FileHandle) throws -> Void) throws {
        let file = paths.inboundFile(id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(file.path, mode | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw InboundError.openFailed(errno) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw InboundError.lockFailed(errno) }
        defer { flock(fd, LOCK_UN) }
        try body(FileHandle(fileDescriptor: fd, closeOnDealloc: false))
    }
}
