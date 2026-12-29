import Foundation

extension SQLite {
    func insertPost(_ message: DockMessage, channel: String, post: ThreadStore.SlackPost) throws {
        _ = try change("""
            INSERT INTO slack_posts(id,channel_id,ts,thread_id,message_id,as_owner,text,created_at)
            VALUES (?,?,?,?,?,?,?,?)
            """, [.text(UUID().uuidString), .text(channel), .text(post.timestamp), .text(message.threadId),
                  .text(message.id), .text(post.asOwner ? "1" : "0"), .text(message.text), .date(message.createdAt)])
    }
}

extension ThreadStore {
    func postingConversation(channel: String, root: String) throws -> String? {
        try readRows("""
            SELECT p.thread_id FROM slack_posts p
            WHERE p.channel_id=? AND p.ts=? AND p.as_owner=0
              AND NOT EXISTS (SELECT 1 FROM slack_threads s WHERE s.thread_id=p.thread_id)
              AND NOT EXISTS (SELECT 1 FROM slack_threads s WHERE s.channel_id=p.channel_id AND s.thread_ts=p.ts)
            """, [.text(channel), .text(root)]) { $0.text(0) }.first ?? nil
    }

    struct Posted {
        let id, channel, ts, text: String
        let date: Date
    }

    enum PostKey {
        case id(String), location(String, String)
    }

    func appPosts(thread: String? = nil, key: PostKey? = nil, limit: Int) throws -> [Posted] {
        var filter = "as_owner=0 AND ts IS NOT NULL"
        var args: [Binding] = []
        if let thread { filter += " AND thread_id=?"; args.append(.text(thread)) }
        switch key {
        case .id(let id): filter += " AND id=?"; args.append(.text(id))
        case .location(let channel, let ts):
            filter += " AND channel_id=? AND ts=?"
            args += [.text(channel), .text(ts)]
        case nil: break
        }
        return try readRows("""
            SELECT id,channel_id,ts,text,created_at FROM slack_posts WHERE \(filter)
            ORDER BY created_at DESC,rowid DESC LIMIT ?
            """, args + [.text(String(limit))]) { row in
            guard let id = row.text(0), let channel = row.text(1), let ts = row.text(2), let text = row.text(3)
            else { throw ThreadStoreError.invalidRow }
            return Posted(id: id, channel: channel, ts: ts, text: text, date: row.date(4))
        }
    }

    struct Destination {
        let target, channel: String
    }

    func recordPublication(_ message: DockMessage, destination: Destination, post: SlackPost) throws {
        let target = SlackContent.redacted(destination.target)
        try transaction { db in
            _ = try db.change("""
                INSERT INTO messages(id,thread_id,role,text,source,created_at,evidence) VALUES (?,?,'dori',?,'slack',?,'[]')
                """, [.text(message.id), .text(message.threadId), .text("Posted to \(target): \(message.text)"),
                      .date(message.createdAt)])
            try db.insertPost(message, channel: destination.channel, post: post)
            return true
        }
    }

    func recordEdit(id: String, text: String) throws {
        try write("UPDATE slack_posts SET text=?,edited_at=? WHERE id=? AND as_owner=0",
                  [.text(text), .date(Date()), .text(id)])
    }

    func hasSlackPost(channel: String, ts: String) throws -> Bool {
        try !readRows("SELECT 1 FROM slack_posts WHERE channel_id=? AND ts=?", [.text(channel), .text(ts)]) { _ in true }.isEmpty
    }

    struct Mirror {
        let id, thread, channel, root, text: String
    }

    func mirrors(team: String) throws -> [Mirror] {
        try readRows("""
            SELECT m.id,m.thread_id,s.channel_id,s.thread_ts,m.text
            FROM slack_threads s JOIN messages m ON m.thread_id=s.thread_id
            WHERE s.team_id=? AND m.role='dori' AND m.source='cli'
              AND NOT EXISTS (SELECT 1 FROM slack_posts p WHERE p.message_id=m.id)
              AND (SELECT i.role='owner' AND i.source='slack' AND i.slack_via='ownerCommand'
                   FROM messages i WHERE i.thread_id=m.thread_id AND i.role IN ('owner','requester')
                   AND i.rowid<m.rowid ORDER BY i.rowid DESC LIMIT 1)
            ORDER BY m.rowid
            """, [.text(team)]) { row in
            guard let id = row.text(0), let thread = row.text(1), let channel = row.text(2),
                  let root = row.text(3), let text = row.text(4) else { throw ThreadStoreError.invalidRow }
            // The reservation and the outgoing post must share the same sanitized copy.
            return Mirror(id: id, thread: thread, channel: channel, root: root, text: SlackContent.redacted(text))
        }
    }

    // Reserve before the network call across all listeners. A missing ts is never editable.
    func reserveMirror(_ item: Mirror) throws -> Bool {
        var claimed = false
        try transaction { db in
            claimed = try db.change("""
                INSERT INTO slack_posts(id,channel_id,thread_id,message_id,as_owner,text,created_at)
                VALUES (?,?,?,?,0,?,?) ON CONFLICT(message_id) DO NOTHING
                """, [.text(UUID().uuidString), .text(item.channel), .text(item.thread), .text(item.id),
                      .text(item.text), .date(Date())])
            return false
        }
        return claimed
    }

    func retryMirror(_ item: Mirror) throws {
        try transaction { db in
            _ = try db.change("DELETE FROM slack_posts WHERE message_id=? AND ts IS NULL", [.text(item.id)])
            return false
        }
    }

    func finishMirror(_ item: Mirror, ts: String) throws {
        guard let time = Double(ts), time.isFinite else { throw ThreadStoreError.invalidRow }
        try transaction { db in
            _ = try db.change("UPDATE slack_posts SET ts=? WHERE message_id=?", [.text(ts), .text(item.id)])
            try db.advanceSlackActivity(item.thread, at: time, appPost: true)
            return true
        }
    }
}
