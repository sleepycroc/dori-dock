import Foundation
import SQLite3

/// One connection per instance. All access after initialization is serialized by `lock`.
public final class ThreadStore: @unchecked Sendable {
    private let lock = NSLock()
    private let database: SQLite
    private let profileId: String

    public init(profileId: String, paths: DockPaths = DockPaths()) throws {
        guard !profileId.isEmpty, profileId != ".", profileId != "..",
              !profileId.contains("/"), !profileId.utf8.contains(0) else {
            throw ThreadStoreError.invalidProfileId
        }
        self.profileId = profileId
        database = try SQLite(file: paths.storeFile(profileId))
    }

    @discardableResult
    func write(_ sql: String, _ values: [Binding]) throws -> Bool {
        let changed = try lock.withLock { try database.change(sql, values) }
        if changed { StoreNotifier.post(profileId: profileId) }
        return changed
    }

    func readRows<T>(_ sql: String, _ values: [Binding], decode: (Row) throws -> T) throws -> [T] {
        try lock.withLock { try database.query(sql, values, decode: decode) }
    }

    func transaction(_ body: (SQLite) throws -> Bool) throws {
        let changed = try lock.withLock {
            try database.execute("BEGIN IMMEDIATE")
            do {
                let changed = try body(database)
                try database.execute("COMMIT")
                return changed
            } catch {
                try database.execute("ROLLBACK")
                throw error
            }
        }
        if changed { StoreNotifier.post(profileId: profileId) }
    }

    private static let threadColumns = """
        id, title, status, created_at, updated_at, lane_key, lane_status, lane_session, last_seen_at, finished_at,
        placement, source, custom_status
        """

    private static let selectThreads = """
        SELECT \(threadColumns), (SELECT json_group_array(label) FROM
            (SELECT label FROM thread_labels WHERE thread_id = threads.id ORDER BY label)) FROM threads
        """

    public func createThread(_ thread: DockThread) throws {
        try insert(thread, ifAbsent: false)
    }

    func ensureThread(_ thread: DockThread) throws -> DockThread {
        if let existing = try self.thread(id: thread.id) { return existing }
        try insert(thread, ifAbsent: true)
        guard let stored = try self.thread(id: thread.id) else { throw ThreadStoreError.missingThread(thread.id) }
        return stored
    }

    private func insert(_ thread: DockThread, ifAbsent: Bool) throws {
        let conflict = ifAbsent ? " ON CONFLICT(id) DO NOTHING" : ""
        try transaction { db in
            guard try db.change("""
                INSERT INTO threads (\(Self.threadColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)\(conflict)
                """, [
                    .text(thread.id), .text(thread.title), .text(thread.status.rawValue),
                    .date(thread.createdAt), .date(thread.updatedAt), .text(thread.lane?.laneKey),
                    .text(thread.lane?.laneStatus), .text(thread.lane?.session), .date(thread.lastSeenAt),
                    .date(thread.finishedAt), .text(thread.placement.rawValue), .text(thread.source.rawValue),
                    .text(thread.customStatus),
                ]) else { return false }
            try Self.insertLabels(thread.labels, for: thread.id, in: db)
            return true
        }
    }

    static func insertLabels(_ labels: [String], for id: String, in db: SQLite) throws {
        for label in labels {
            _ = try db.change("INSERT OR IGNORE INTO thread_labels VALUES (?, ?)", [.text(id), .text(label)])
        }
    }

    public func labels(threadId: String) throws -> [String] {
        try readRows("SELECT label FROM thread_labels WHERE thread_id = ? ORDER BY label", [.text(threadId)]) {
            $0.text(0)
        }.compactMap { $0 }
    }

    public func setCustomStatus(threadId: String, statusId: String?) throws {
        try update(threadId, "custom_status = ?", [.text(statusId)])
    }

    public func setPlacement(threadId: String, _ placement: ThreadPlacement) throws {
        try update(threadId, "placement = ?, pulled_out_at = ?",
                   [.text(placement.rawValue), .date(placement == .main ? Date() : nil)])
    }

    private static func decodeThread(_ row: Row) throws -> DockThread {
        guard let id = row.text(0), let status = row.text(2).flatMap(ThreadStatus.init(rawValue:)),
              let placement = row.text(10).flatMap(ThreadPlacement.init(rawValue:)),
              let source = row.text(11).flatMap(DockSource.init(rawValue:)), let labels = row.text(13) else {
            throw ThreadStoreError.invalidRow
        }
        return DockThread(
            id: id, title: row.text(1), status: status, createdAt: row.date(3), updatedAt: row.date(4),
            lane: row.text(5).map { LaneLink(laneKey: $0, laneStatus: row.text(6), session: row.text(7)) },
            lastSeenAt: sqlite3_column_type(row.statement, 8) == SQLITE_NULL ? nil : row.date(8),
            finishedAt: sqlite3_column_type(row.statement, 9) == SQLITE_NULL ? nil : row.date(9),
            placement: placement, source: source, customStatus: row.text(12),
            labels: try JSONDecoder().decode([String].self, from: Data(labels.utf8))
        )
    }

    public func thread(id: String) throws -> DockThread? {
        try lock.withLock {
            try database.query("\(Self.selectThreads) WHERE id = ?",
                               [.text(id)], decode: Self.decodeThread).first
        }
    }

    public func threads() throws -> [DockThread] {
        try lock.withLock {
            try database.query("\(Self.selectThreads) ORDER BY updated_at DESC, id",
                               decode: Self.decodeThread)
        }
    }

    private func update(_ id: String, _ assignments: String, _ values: [Binding]) throws {
        guard try write("UPDATE threads SET \(assignments) WHERE id = ?", values + [.text(id)]) else {
            throw ThreadStoreError.missingThread(id)
        }
    }

    public func updateTitle(id: String, title: String?, at date: Date = Date()) throws {
        try update(id, "title = ?, updated_at = max(updated_at, ?)", [.text(title), .date(date)])
    }

    public func updateStatus(id: String, status: ThreadStatus, at date: Date = Date()) throws {
        // Compare against the stored status so concurrent done events preserve the first finish.
        try update(id, """
            finished_at = CASE WHEN status = ? THEN finished_at ELSE ? END,
            status = ?, updated_at = max(updated_at, ?)
            """, [.text(status.rawValue), .date(status == .done ? date : nil), .text(status.rawValue), .date(date)])
    }

    public func updateLane(id: String, lane: LaneLink?, at date: Date = Date()) throws {
        try update(id, "lane_key = ?, lane_status = ?, lane_session = ?, updated_at = max(updated_at, ?)", [
            .text(lane?.laneKey), .text(lane?.laneStatus), .text(lane?.session), .date(date),
        ])
    }

    /// Reading a conversation does not reorder the thread list.
    public func markSeen(id: String, at date: Date = Date()) throws {
        try update(id, "last_seen_at = ?", [.date(date)])
    }

    private static let messageColumns = """
        id, thread_id, role, text, raw_input, source, created_at, lane_key, evidence, slack_user_id, slack_user_name,
        slack_via, slack_mention
        """

    /// Returns false for an already imported ID. The insert and activity trigger commit together.
    @discardableResult
    public func appendMessage(_ message: DockMessage) throws -> Bool {
        let evidence = try JSONEncoder().encode(message.evidence)
        return try write("""
            INSERT INTO messages (\(Self.messageColumns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO NOTHING
            """, [
                .text(message.id), .text(message.threadId), .text(message.role.rawValue),
                .text(message.text), .text(message.rawInput), .text(message.source.rawValue),
                .date(message.createdAt), .text(message.laneKey), .text(String(decoding: evidence, as: UTF8.self)),
                .text(message.slackAuthor?.userId), .text(message.slackAuthor?.userName),
                .text(message.slackVia?.rawValue), .text(message.slackMention?.rawValue),
            ])
    }

    public func hasMessage(id: String) throws -> Bool {
        try lock.withLock {
            try database.query("SELECT 1 FROM messages WHERE id = ?", [.text(id)]) { _ in true }.first ?? false
        }
    }

    func threadForMessage(_ id: String) throws -> String? {
        try lock.withLock {
            try database.query("SELECT thread_id FROM messages WHERE id = ?", [.text(id)]) { $0.text(0) }.first ?? nil
        }
    }

    public func messages(threadId: String) throws -> [DockMessage] {
        try lock.withLock {
            try database.query("""
                SELECT \(Self.messageColumns), requester_thread FROM messages WHERE thread_id = ? ORDER BY created_at, rowid
                """, [.text(threadId)]) { row in
                guard let id = row.text(0), let thread = row.text(1),
                      let role = row.text(2).flatMap(MessageRole.init(rawValue:)),
                      let text = row.text(3), let source = row.text(5).flatMap(InputSource.init(rawValue:)),
                      let evidence = row.text(8) else {
                    throw ThreadStoreError.invalidRow
                }
                var message = DockMessage(
                    id: id, threadId: thread, role: role, text: text, rawInput: row.text(4),
                    source: source, createdAt: row.date(6), laneKey: row.text(7),
                    evidence: try JSONDecoder().decode([String].self, from: Data(evidence.utf8))
                )
                if let userId = row.text(9), let userName = row.text(10) {
                    message.slackAuthor = .init(userId: userId, userName: userName)
                }
                message.slackVia = row.text(11).flatMap(SlackVia.init(rawValue:))
                message.slackMention = row.text(12).flatMap(SlackMention.init(rawValue:))
                message.requesterThread = row.text(13)
                return message
            }
        }
    }
}
