import Foundation

extension ThreadStore {
    struct SlackActivity {
        let team, channel, root, ts: String
    }

    // Advance activity before routing, but judge this event against the previous window.
    func noteSlackActivity(_ event: SlackActivity, isFollowUp: () -> Bool) throws -> Double? {
        guard let time = Double(event.ts), time.isFinite else { throw ThreadStoreError.invalidRow }
        let key: [Binding] = [.text(event.team), .text(event.channel), .text(event.root)]
        var firstReply: Double?
        try transaction { db in
            guard let activity = try db.query("""
                SELECT app_replied_at, last_activity_at FROM slack_threads
                WHERE team_id = ? AND channel_id = ? AND thread_ts = ?
                """, key, decode: { (first: $0.real(0), last: $0.real(1)) }).first else { return false }
            _ = try db.change("""
                UPDATE slack_threads SET last_activity_at = ?1
                WHERE team_id = ?2 AND channel_id = ?3 AND thread_ts = ?4
                    AND (last_activity_at IS NULL OR last_activity_at < ?1)
                """, [.text(event.ts)] + key)
            guard let first = activity.first, time > first, let last = activity.last else { return false }
            if time - last <= 259_200 {
                firstReply = first
            } else if isFollowUp() {
                // A retry must not qualify against the activity bump made by its own first delivery.
                _ = try db.change("INSERT OR IGNORE INTO slack_seen VALUES (?, ?)",
                                  [.text(event.channel), .text(event.ts)])
            }
            return false
        }
        return firstReply
    }
}
