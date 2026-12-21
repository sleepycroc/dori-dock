import SQLite3

extension SQLite {
    // Called only during open. Closing the connection rolls back a failed migration.
    func migrate() throws {
        try execute("""
            BEGIN IMMEDIATE;
            CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY);
            """)
        let versions = try query("SELECT version FROM schema_migrations ORDER BY version DESC") {
            sqlite3_column_int($0.statement, 0)
        }
        switch versions.first {
        case nil:
            try execute("""
                CREATE TABLE threads (
                    id TEXT PRIMARY KEY NOT NULL,
                    title TEXT,
                    status TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL,
                    lane_key TEXT,
                    lane_status TEXT,
                    lane_session TEXT,
                    last_seen_at REAL
                );
                CREATE TABLE messages (
                    id TEXT PRIMARY KEY NOT NULL,
                    thread_id TEXT NOT NULL REFERENCES threads(id),
                    role TEXT NOT NULL,
                    text TEXT NOT NULL,
                    raw_input TEXT,
                    source TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    lane_key TEXT,
                    evidence TEXT NOT NULL CHECK(json_valid(evidence))
                );
                CREATE INDEX threads_by_activity ON threads(updated_at DESC, id);
                CREATE INDEX messages_by_thread ON messages(thread_id, created_at);
                CREATE TRIGGER message_activity AFTER INSERT ON messages BEGIN
                    UPDATE threads SET updated_at = max(updated_at, NEW.created_at)
                    WHERE id = NEW.thread_id;
                END;
                INSERT INTO schema_migrations VALUES (1);
                """)
            fallthrough
        case 1:
            try execute("""
                ALTER TABLE threads ADD COLUMN finished_at REAL;
                INSERT INTO schema_migrations VALUES (2);
                """)
        case 2: break
        case let version?: throw ThreadStoreError.unsupportedSchema(version)
        }
        try execute("COMMIT")
    }
}
