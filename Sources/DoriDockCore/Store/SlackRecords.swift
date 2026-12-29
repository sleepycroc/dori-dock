import Foundation

public struct SlackThread: Sendable, Equatable {
    public enum Origin: String, Sendable { case request, owner }
    public let threadId, teamId, channelId, channelName, threadTs: String
    public let requesterId, requesterName, permalink: String
    public let createdAt: Date
    public internal(set) var origin: Origin = .request
}

struct SlackRequest {
    let link: SlackThread
    let ts, text: String
    var via: SlackVia = .app
    var mention: SlackMention?
    var ownerName: String?
    var rules: RuleResolution?
    var requesterThread: String?
}

struct SlackRequestContext: Equatable {
    let id: String
    let requester: String
    let via: SlackVia
    let mention: SlackMention?
    let ownerResponded: Bool
    var rules: RuleResolution?

    // Request IDs are slack:<channel>:<message ts>, not the thread root ts.
    var timestamp: Double? { id.split(separator: ":").last.flatMap { Double($0) } }
}

public struct SlackTodo: Sendable, Equatable, Identifiable {
    public enum Status: String, Sendable { case open, done }
    public let id, threadId, text: String
    public let status: Status
    public let createdAt: Date
    public let doneAt: Date?
}

extension ThreadStore {
    private static let linkColumns = """
        thread_id, team_id, channel_id, channel_name, thread_ts, requester_id, requester_name, permalink, created_at, origin
        """

    private static func decodeLink(_ row: Row) throws -> SlackThread {
        guard let thread = row.text(0), let team = row.text(1), let channel = row.text(2),
              let name = row.text(3), let ts = row.text(4), let user = row.text(5),
              let requester = row.text(6), let permalink = row.text(7),
              let origin = row.text(9).flatMap(SlackThread.Origin.init(rawValue:)) else { throw ThreadStoreError.invalidRow }
        return SlackThread(threadId: thread, teamId: team, channelId: channel, channelName: name, threadTs: ts,
                           requesterId: user, requesterName: requester, permalink: permalink, createdAt: row.date(8), origin: origin)
    }

    public func slackThread(threadId: String) throws -> SlackThread? {
        try readRows("SELECT \(Self.linkColumns) FROM slack_threads WHERE thread_id = ?",
                     [.text(threadId)], decode: Self.decodeLink).first
    }

    public func slackThreads() throws -> [SlackThread] {
        try readRows("SELECT \(Self.linkColumns) FROM slack_threads", [], decode: Self.decodeLink)
    }

    func hasOwnerMessage(in thread: String, after date: Date) throws -> Bool {
        // Receipt time orders the feed; a replay must also have been sent after the draft.
        try readRows("""
            SELECT m.source, m.id, s.channel_id
            FROM messages m LEFT JOIN slack_threads s ON s.thread_id = m.thread_id
            WHERE m.thread_id = ? AND m.role = 'owner' AND m.created_at > ?
              AND (m.source != 'slack' OR (m.slack_via = 'ownerCommand' AND m.slack_user_id = s.requester_id))
            """, [.text(thread), .date(date)]) { row in
            guard row.text(0) == "slack" else { return true }
            guard let id = row.text(1), let channel = row.text(2) else { return false }
            let prefix = "slack:\(channel):"
            guard id.hasPrefix(prefix), let sent = Double(id.dropFirst(prefix.count)), sent.isFinite else { return false }
            return sent > date.timeIntervalSince1970
        }.contains(true)
    }

    func latestSlackRequest(threadId: String, includeOwnerCommands: Bool = false) throws -> SlackRequestContext {
        let result = try readRows("""
            SELECT m.id, m.slack_via, m.slack_mention, EXISTS(
                SELECT 1 FROM messages o WHERE o.thread_id = m.thread_id AND o.role = 'owner'
                    AND o.created_at > m.created_at
            ), coalesce(m.slack_user_id,s.requester_id), m.block_rules
            FROM messages m JOIN slack_threads s ON s.thread_id=m.thread_id WHERE m.thread_id = ?
              AND (m.role = 'requester' OR (m.role = 'owner' AND m.slack_via = ?))
            ORDER BY m.created_at DESC, m.rowid DESC LIMIT 1
            """, [.text(threadId), .text(includeOwnerCommands ? SlackVia.ownerCommand.rawValue : nil)]) { row in
            guard let id = row.text(0), let requester = row.text(4) else { throw ThreadStoreError.invalidRow }
            return SlackRequestContext(id: id, requester: requester, via: row.text(1).flatMap(SlackVia.init(rawValue:)) ?? .app,
                                       mention: row.text(2).flatMap(SlackMention.init(rawValue:)),
                                       ownerResponded: row.text(3) == "1",
                                       rules: try row.text(5).map { try JSONDecoder().decode(RuleResolution.self, from: Data($0.utf8)) })
        }
        guard let request = result.first else { throw UsageError(message: "No Slack request in this thread.") }
        return request
    }

    public func slackThreadRoutes() throws -> [String: SlackVia] {
        let rows = try readRows("""
            SELECT thread_id, slack_via FROM messages
            WHERE role = 'requester' AND slack_via != 'followUp'
            ORDER BY created_at, rowid
            """, []) { row -> (String, SlackVia)? in
            guard let threadId = row.text(0),
                  let via = row.text(1).flatMap(SlackVia.init(rawValue:)) else { return nil }
            return (threadId, via)
        }
        var routes: [String: SlackVia] = [:]
        for entry in rows {
            if let (threadId, via) = entry {
                routes[threadId] = via
            }
        }
        return routes
    }

    public func slackTodos(threadId: String) throws -> [SlackTodo] {
        try readRows("""
            SELECT id, text, status, created_at, done_at FROM slack_todos WHERE thread_id = ? ORDER BY created_at, rowid
            """, [.text(threadId)]) { row in
            guard let id = row.text(0), let text = row.text(1),
                  let status = row.text(2).flatMap(SlackTodo.Status.init(rawValue:)) else {
                throw ThreadStoreError.invalidRow
            }
            return SlackTodo(id: id, threadId: threadId, text: text, status: status,
                             createdAt: row.date(3), doneAt: status == .done ? row.date(4) : nil)
        }
    }

    public func completeSlackTodo(threadId: String, todoId: String) throws {
        guard try write("""
            UPDATE slack_todos SET status = 'done', done_at = coalesce(done_at, ?) WHERE thread_id = ? AND id = ?
            """, [.date(Date()), .text(threadId), .text(todoId)]) else {
            throw UsageError(message: "No such Slack to-do in this thread.")
        }
    }

    public func slackCursor(channelId: String) throws -> String? {
        try readRows("SELECT last_ts FROM slack_cursor WHERE channel_id = ?", [.text(channelId)]) {
            $0.text(0)
        }.first ?? nil
    }

    public func advanceSlackCursor(channelId: String, ts: String) throws {
        try transaction { db in
            _ = try db.change("""
                INSERT INTO slack_cursor VALUES (?, ?) ON CONFLICT(channel_id) DO UPDATE SET last_ts = excluded.last_ts
                WHERE CAST(excluded.last_ts AS REAL) > CAST(last_ts AS REAL)
                """, [.text(channelId), .text(ts)])
            return false
        }
    }

    public func hasSeenSlack(channelId: String, ts: String) throws -> Bool {
        try readRows("SELECT 1 FROM slack_seen WHERE channel_id = ? AND ts = ?", [.text(channelId), .text(ts)]) {
            _ in true
        }.first ?? false
    }

    @discardableResult
    func recordSlackRequest(_ request: SlackRequest, deliver: (DockMessage) throws -> Void) throws -> Bool {
        guard request.via != .ownerCommand else { throw InboundError.invalidOwnerMessage }
        return try recordInbound(request, origin: .request) { message, _ in try deliver(message) }
    }

    func recordSlackOwnerCommand(_ request: SlackRequest, command: SlackOwnerCommand,
                                 deliver: (DockMessage, LaneLink?, Bool) throws -> Void) throws -> Bool {
        guard request.via == .ownerCommand, command.author == request.link.requesterId,
              command.messageID == "slack:\(request.link.channelId):\(request.ts)",
              command.text == request.text else { throw InboundError.invalidOwnerMessage }
        return try recordInbound(request, origin: .owner) { message, db in
            let context = try db.query("SELECT title,lane_key,lane_status FROM threads WHERE id=?",
                                       [.text(message.threadId)]) { row in
                (row.text(1).map { LaneLink(laneKey: $0, laneStatus: row.text(2)) },
                 row.text(0)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            guard let (lane, unnamed) = context.first else { throw ThreadStoreError.invalidRow }
            try deliver(message, lane, unnamed)
        }
    }

    private func recordInbound(_ request: SlackRequest, origin: SlackThread.Origin,
                               deliver: (DockMessage, SQLite) throws -> Void) throws -> Bool {
        let link = request.link
        var delivered = false
        try transaction { db in
            let key: [Binding] = [.text(link.channelId), .text(link.threadTs)]
            guard try db.change("INSERT OR IGNORE INTO slack_seen VALUES (?, ?)",
                                [.text(link.channelId), .text(request.ts)]) else { return false }
            let existing = try db.query("""
                SELECT \(Self.linkColumns) FROM slack_threads WHERE channel_id = ? AND thread_ts = ?
                """, key, decode: Self.decodeLink).first
            if let existing {
                guard existing.teamId == link.teamId else { throw ThreadStoreError.invalidRow }
            } else if request.requesterThread == nil {
                let suffix = link.channelId.hasPrefix("D") ? " (DM)" : " in #\(link.channelName)"
                let title = link.requesterName + (request.ownerName.map { " mentioned \($0)" } ?? "") + suffix
                let main = request.rules?.placement == .newConversation
                _ = try db.change("""
                    INSERT INTO threads(id,title,status,created_at,updated_at,source,placement,pulled_out_at)
                    VALUES (?,?,'working',?,?,'slack',?,?)
                    """, [.text(link.threadId), .text(origin == .owner ? nil : title), .date(link.createdAt),
                          .date(link.createdAt), .text(main ? "main" : "slackDori"), .date(main ? link.createdAt : nil)])
                try Self.insertLabels(["source:slack", "channel:\(link.channelName)"], for: link.threadId, in: db)
                _ = try db.change("""
                    INSERT INTO slack_threads (\(Self.linkColumns), last_activity_at) VALUES (?,?,?,?,?,?,?,?,?,?,?)
                    """, [
                    .text(link.threadId), .text(link.teamId), .text(link.channelId), .text(link.channelName),
                    .text(link.threadTs), .text(link.requesterId), .text(link.requesterName),
                    .text(link.permalink), .date(link.createdAt), .text(origin.rawValue), .text(request.ts),
                ])
            }
            var message = DockMessage(
                id: "slack:\(link.channelId):\(request.ts)", threadId: existing?.threadId ?? link.threadId,
                role: origin == .owner ? .owner : .requester, text: request.text, source: .slack, createdAt: link.createdAt
            )
            message.slackAuthor = .init(userId: SlackContent.redacted(link.requesterId),
                                        userName: SlackContent.redacted(link.requesterName))
            message.slackVia = request.via
            message.slackMention = request.mention
            try db.saveSlackMessage(message, status: .working)
            if let rules = request.rules {
                _ = try db.change("UPDATE messages SET block_rules=?, requester_thread=? WHERE id=?",
                                  [.text(try modeJSON(rules)), .text(existing == nil ? request.requesterThread : nil),
                                   .text(message.id)])
                if let conflict = rules.conflict {
                    let notice = DockMessage(id: UUID().uuidString, threadId: message.threadId, role: .dori,
                                             text: conflict, source: .slack, createdAt: message.createdAt)
                    try db.saveSlackMessage(notice, status: .working)
                }
                // A restricted owner command cannot travel as an unrestricted owner line.
                if origin == .owner && rules.action != .workNow {
                    let notice = DockMessage(id: UUID().uuidString, threadId: message.threadId, role: .dori,
                                             text: "Owner command held.\(rules.policy)", source: .slack, createdAt: message.createdAt)
                    try db.saveSlackMessage(notice, status: .waiting)
                    return true
                }
            }
            try deliver(message, db)
            delivered = true
            return true
        }
        return delivered
    }

    struct SlackPost {
        let timestamp: String
        let asOwner: Bool
    }

    func recordSlackReply(_ message: DockMessage, todo: String?, post: SlackPost? = nil, pullOut: Bool = true) throws {
        try transaction { db in
            try db.saveSlackMessage(message, status: .waiting)
            if let post {
                guard let channel = try db.query("SELECT channel_id FROM slack_threads WHERE thread_id=?",
                                                 [.text(message.threadId)], decode: { $0.text(0) }).first ?? nil
                else { throw ThreadStoreError.invalidRow }
                try db.insertPost(message, channel: channel, post: post)
            }
            try db.advanceSlackActivity(message.threadId, at: post.flatMap { Double($0.timestamp) } ?? message.createdAt.timeIntervalSince1970,
                                        appPost: post?.asOwner != true)
            if let todo {
                _ = try db.change("INSERT INTO slack_todos VALUES (?, ?, ?, 'open', ?, NULL)", [
                    .text(UUID().uuidString), .text(message.threadId), .text(todo), .date(message.createdAt),
                ])
                if pullOut {
                    _ = try db.change("""
                        UPDATE threads SET placement='main', pulled_out_at=? WHERE id=? AND placement='slackDori'
                        """, [.date(message.createdAt), .text(message.threadId)])
                }
            }
            return true
        }
    }
}

private extension SQLite {
    func saveSlackMessage(_ message: DockMessage, status: ThreadStatus) throws {
        _ = try change("""
            INSERT INTO messages(id, thread_id, role, text, source, created_at, evidence, slack_user_id, slack_user_name,
                                 slack_via, slack_mention)
            VALUES (?,?,?,?,'slack',?,'[]',?,?,?,?)
            """, [.text(message.id), .text(message.threadId), .text(message.role.rawValue),
                  .text(message.text), .date(message.createdAt),
                  .text(message.slackAuthor?.userId), .text(message.slackAuthor?.userName),
                  .text(message.slackVia?.rawValue), .text(message.slackMention?.rawValue)])
        _ = try change("UPDATE threads SET status = ?, finished_at = NULL WHERE id = ?",
                       [.text(status.rawValue), .text(message.threadId)])
    }
}
