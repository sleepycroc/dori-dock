import Foundation

extension SlackThread {
    public var isDirectMessage: Bool { channelId.hasPrefix("D") }

    public var channelLabel: String {
        if isDirectMessage { return "DM" }
        return channelName.hasPrefix("#") ? channelName : "#\(channelName)"
    }

    public var senderSubtitleLabel: String {
        origin == .owner ? "You" : requesterName
    }

    public func showsOwnerMention(via: SlackVia?) -> Bool {
        origin != .owner && (via == .owner || via == .both)
    }
}

extension ThreadStore {
    func openSlackTodoCounts() throws -> [String: Int] {
        let counts = try readRows("""
            SELECT thread_id, count(*) FROM slack_todos WHERE status = 'open' GROUP BY thread_id
            """, []) { row in
            guard let id = row.text(0), let count = row.text(1).flatMap(Int.init) else {
                throw ThreadStoreError.invalidRow
            }
            return (id, count)
        }
        return Dictionary(uniqueKeysWithValues: counts)
    }
}
