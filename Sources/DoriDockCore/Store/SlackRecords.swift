import Foundation

public struct SlackThread: Sendable, Equatable {
    public let threadId, teamId, channelId, channelName, threadTs: String
    public let requesterId, requesterName, permalink: String
    public let createdAt: Date
}

struct SlackRequest {
    let link: SlackThread
    let ts, text: String
    var via: SlackVia = .app
    var mention: SlackMention?
    var ownerName: String?
}

struct SlackRequestContext: Equatable {
    let id: String
    let via: SlackVia
    let mention: SlackMention?
    let ownerResponded: Bool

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
        thread_id, team_id, channel_id, channel_name, thread_ts, requester_id, requester_name, permalink, created_at
        """

    private static func decodeLink(_ row: Row) throws -> SlackThread {
        guard let thread = row.text(0), let team = row.text(1), let channel = row.text(2),
              let name = row.text(3), let ts = row.text(4), let user = row.text(5),
              let requester = row.text(6), let permalink = row.text(7) else { throw ThreadStoreError.invalidRow }
        return SlackThread(threadId: thread, teamId: team, channelId: channel, channelName: name, threadTs: ts,
                           requesterId: user, requesterName: requester, permalink: permalink, createdAt: row.date(8))
    }

    public func slackThread(threadId: String) throws -> SlackThread? {
        try readRows("SELECT \(Self.linkColumns) FROM slack_threads WHERE thread_id = ?",
                     [.text(threadId)], decode: Self.decodeLink).first
    }

    public func slackThreads() throws -> [SlackThread] {
        try readRows("SELECT \(Self.linkColumns) FROM slack_threads", [], decode: Self.decodeLink)
    }

    func hasOwnerMessage(in thread: String, after date: Date) throws -> Bool {
        try !readRows("""
            SELECT 1 FROM messages WHERE thread_id = ? AND role = 'owner' AND source != 'slack'
            AND created_at > ? LIMIT 1
            """, [.text(thread), .date(date)]) { _ in true }.isEmpty
    }

    func latestSlackRequest(threadId: String) throws -> SlackRequestContext {
        let result = try readRows("""
            SELECT m.id, m.slack_via, m.slack_mention, EXISTS(
                SELECT 1 FROM messages o WHERE o.thread_id = m.thread_id AND o.role = 'owner'
                    AND o.created_at > m.created_at
            ) FROM messages m WHERE m.thread_id = ? AND m.role = 'requester'
            ORDER BY m.created_at DESC, m.rowid DESC LIMIT 1
            """, [.text(threadId)]) { row in
            guard let id = row.text(0) else { throw ThreadStoreError.invalidRow }
            return SlackRequestContext(id: id, via: row.text(1).flatMap(SlackVia.init(rawValue:)) ?? .app,
                                       mention: row.text(2).flatMap(SlackMention.init(rawValue:)),
                                       ownerResponded: row.text(3) == "1")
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

    func recordSlackRequest(_ request: SlackRequest, deliver: (DockMessage) throws -> Void) throws {
        let link = request.link
        try transaction { db in
            let key: [Binding] = [.text(link.channelId), .text(link.threadTs)]
            guard try db.change("INSERT OR IGNORE INTO slack_seen VALUES (?, ?)",
                                [.text(link.channelId), .text(request.ts)]) else { return false }
            let existing = try db.query("""
                SELECT \(Self.linkColumns) FROM slack_threads WHERE channel_id = ? AND thread_ts = ?
                """, key, decode: Self.decodeLink).first
            if let existing {
                guard existing.teamId == link.teamId else { throw ThreadStoreError.invalidRow }
            } else {
                let suffix = link.channelId.hasPrefix("D") ? " (DM)" : " in #\(link.channelName)"
                let title = link.requesterName + (request.ownerName.map { " mentioned \($0)" } ?? "") + suffix
                _ = try db.change("""
                    INSERT INTO threads(id,title,status,created_at,updated_at) VALUES (?,?,'working',?,?)
                    """, [.text(link.threadId), .text(title), .date(link.createdAt), .date(link.createdAt)])
                _ = try db.change("""
                    INSERT INTO slack_threads (\(Self.linkColumns), last_activity_at) VALUES (?,?,?,?,?,?,?,?,?,?)
                    """, [
                    .text(link.threadId), .text(link.teamId), .text(link.channelId), .text(link.channelName),
                    .text(link.threadTs), .text(link.requesterId), .text(link.requesterName),
                    .text(link.permalink), .date(link.createdAt), .text(request.ts),
                ])
            }
            var message = DockMessage(
                id: "slack:\(link.channelId):\(request.ts)", threadId: existing?.threadId ?? link.threadId,
                role: .requester, text: request.text, source: .slack, createdAt: link.createdAt
            )
            message.slackAuthor = .init(userId: SlackContent.redacted(link.requesterId),
                                        userName: SlackContent.redacted(link.requesterName))
            message.slackVia = request.via
            message.slackMention = request.mention
            try db.saveSlackMessage(message, status: .working)
            try deliver(message)
            return true
        }
    }

    struct SlackPost {
        let timestamp: Double
        let asOwner: Bool
    }

    func recordSlackReply(_ message: DockMessage, todo: String?, post: SlackPost? = nil) throws {
        try transaction { db in
            try db.saveSlackMessage(message, status: .waiting)
            let time = String(post?.timestamp ?? message.createdAt.timeIntervalSince1970)
            _ = try db.change("""
                UPDATE slack_threads SET app_replied_at = coalesce(app_replied_at, ?),
                    last_activity_at = max(coalesce(last_activity_at, 0), CAST(? AS REAL))
                WHERE thread_id = ?
                """, [.text(post?.asOwner == true ? nil : time), .text(time), .text(message.threadId)])
            if let todo {
                _ = try db.change("INSERT INTO slack_todos VALUES (?, ?, ?, 'open', ?, NULL)", [
                    .text(UUID().uuidString), .text(message.threadId), .text(todo), .date(message.createdAt),
                ])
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
