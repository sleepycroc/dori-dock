import Foundation

private let slackWatchWindow: TimeInterval = 3 * 24 * 60 * 60

extension ThreadStore {
    public func slackLinked(threadIds: [String], now: Date = Date()) throws -> Set<String> {
        guard !threadIds.isEmpty else { return [] }
        let cutoff = now.addingTimeInterval(-slackWatchWindow)
        let rows = try readRows("""
            SELECT thread_id FROM slack_threads
            UNION
            SELECT p.thread_id FROM slack_posts p WHERE p.as_owner=0 AND p.ts IS NOT NULL AND
              (p.created_at >= ? OR EXISTS (
                SELECT 1 FROM messages m WHERE m.thread_id=p.thread_id AND m.requester_thread=p.thread_id
                  AND m.slack_via='followUp' AND m.created_at >= ?))
            """, [.date(cutoff), .date(cutoff)]) {
                $0.text(0)
            }
        return Set(threadIds).intersection(rows.compactMap { $0 })
    }

    struct SlackActivity {
        let team, channel, root, ts: String
    }

    func noteSlackActivity(_ event: SlackActivity) throws -> Bool {
        guard let time = Double(event.ts), time.isFinite else { throw ThreadStoreError.invalidRow }
        let key: [Binding] = [.text(event.team), .text(event.channel), .text(event.root)]
        var watched = false
        try transaction { db in
            guard let id = try db.query("""
                SELECT thread_id FROM slack_threads
                WHERE team_id = ? AND channel_id = ? AND thread_ts = ?
                """, key, decode: { $0.text(0) }).first ?? nil else { return false }
            watched = try db.advanceSlackActivity(id, at: time, appPost: false)
            return false
        }
        return watched
    }
}

extension SQLite {
    // Expire the watch without moving the clock. A delayed event cannot reopen it.
    @discardableResult
    func advanceSlackActivity(_ id: String, at time: Double, appPost: Bool) throws -> Bool {
        guard let activity = try query("""
            SELECT app_replied_at, last_activity_at FROM slack_threads WHERE thread_id = ?
            """, [.text(id)], decode: { (first: $0.real(0), last: $0.real(1)) }).first else {
            throw ThreadStoreError.invalidRow
        }
        let expired = activity.last.map { time - $0 > slackWatchWindow } ?? true
        if expired && !appPost {
            if activity.first != nil {
                _ = try change("UPDATE slack_threads SET app_replied_at = NULL WHERE thread_id = ?", [.text(id)])
            }
            return false
        }
        let first = expired ? nil : activity.first
        let start = first ?? (appPost ? time : nil)
        let last = max(activity.last ?? time, time)
        if start != activity.first || last != activity.last {
            _ = try change("UPDATE slack_threads SET app_replied_at = ?, last_activity_at = ? WHERE thread_id = ?",
                           [.text(start.map { String($0) }), .text(String(last)), .text(id)])
        }
        return first.map { time > $0 } ?? false
    }
}
