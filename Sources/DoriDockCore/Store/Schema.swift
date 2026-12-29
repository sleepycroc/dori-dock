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
            fallthrough
        case 2:
            try execute("""
                CREATE TABLE slack_threads (
                    thread_id TEXT PRIMARY KEY NOT NULL REFERENCES threads(id),
                    team_id TEXT NOT NULL, channel_id TEXT NOT NULL, channel_name TEXT NOT NULL,
                    thread_ts TEXT NOT NULL, requester_id TEXT NOT NULL, requester_name TEXT NOT NULL,
                    permalink TEXT NOT NULL, created_at REAL NOT NULL, UNIQUE(channel_id, thread_ts)
                );
                CREATE TABLE slack_todos (
                    id TEXT PRIMARY KEY NOT NULL, thread_id TEXT NOT NULL REFERENCES slack_threads(thread_id),
                    text TEXT NOT NULL, status TEXT NOT NULL CHECK(status IN ('open','done')),
                    created_at REAL NOT NULL, done_at REAL
                );
                CREATE INDEX slack_todos_by_thread ON slack_todos(thread_id, created_at);
                CREATE TABLE slack_seen (
                    channel_id TEXT NOT NULL, ts TEXT NOT NULL, PRIMARY KEY(channel_id, ts)
                );
                CREATE TABLE slack_cursor (channel_id TEXT PRIMARY KEY NOT NULL, last_ts TEXT NOT NULL);
                INSERT INTO schema_migrations VALUES (3);
                """)
            fallthrough
        case 3:
            try execute("""
                ALTER TABLE messages ADD COLUMN slack_user_id TEXT;
                ALTER TABLE messages ADD COLUMN slack_user_name TEXT;
                INSERT INTO schema_migrations VALUES (4);
                """)
            fallthrough
        case 4:
            try execute("""
                ALTER TABLE messages ADD COLUMN slack_via TEXT CHECK(slack_via IN ('app','owner','both'));
                ALTER TABLE messages ADD COLUMN slack_mention TEXT CHECK(slack_mention IN ('personal','here','channel','group'));
                INSERT INTO schema_migrations VALUES (5);
                """)
            fallthrough
        case 5:
            try execute("""
                ALTER TABLE slack_threads ADD COLUMN app_replied_at REAL;
                ALTER TABLE slack_threads ADD COLUMN last_activity_at REAL;
                -- Legacy replies have UUIDs, so convert their Foundation reference dates to Unix seconds.
                UPDATE slack_threads SET (app_replied_at, last_activity_at) = (
                    -- Only these routes always prohibited sending as the owner. Unknown routes are ambiguous.
                    SELECT CASE WHEN min(CASE WHEN role = 'requester'
                                              THEN coalesce(slack_via IN ('owner','both'), 0) END) = 1
                                THEN min(CASE WHEN role = 'dori' THEN created_at + 978307200 END) END,
                           max(CASE WHEN id LIKE 'slack:' || slack_threads.channel_id || ':%'
                                    THEN CAST(substr(id, length(slack_threads.channel_id) + 8) AS REAL)
                                    ELSE created_at + 978307200 END)
                    FROM messages WHERE thread_id = slack_threads.thread_id AND source = 'slack'
                );
                ALTER TABLE messages ADD COLUMN slack_route TEXT CHECK(slack_route IN ('app','owner','both','followUp'));
                UPDATE messages SET slack_route = slack_via WHERE slack_via IS NOT NULL;
                ALTER TABLE messages DROP COLUMN slack_via;
                ALTER TABLE messages RENAME COLUMN slack_route TO slack_via;
                INSERT INTO schema_migrations VALUES (6);
                """)
            fallthrough
        case 6:
            try execute("""
                ALTER TABLE slack_threads ADD COLUMN origin TEXT NOT NULL DEFAULT 'request' CHECK(origin IN ('request','owner'));
                ALTER TABLE messages ADD COLUMN slack_route TEXT CHECK(slack_route IN ('app','owner','both','followUp','ownerCommand'));
                UPDATE messages SET slack_route = slack_via WHERE slack_via IS NOT NULL;
                ALTER TABLE messages DROP COLUMN slack_via;
                ALTER TABLE messages RENAME COLUMN slack_route TO slack_via;
                CREATE TABLE slack_posts (
                    id TEXT PRIMARY KEY NOT NULL, channel_id TEXT NOT NULL, ts TEXT,
                    thread_id TEXT NOT NULL REFERENCES threads(id), message_id TEXT UNIQUE NOT NULL REFERENCES messages(id),
                    as_owner INTEGER NOT NULL, text TEXT NOT NULL, created_at REAL NOT NULL, edited_at REAL,
                    UNIQUE(channel_id, ts)
                );
                INSERT INTO schema_migrations VALUES (7);
                """)
            fallthrough
        case 7:
            try execute("""
                ALTER TABLE threads ADD COLUMN placement TEXT NOT NULL DEFAULT 'main' CHECK(placement IN ('main','slackDori'));
                ALTER TABLE threads ADD COLUMN source TEXT NOT NULL DEFAULT 'dock' CHECK(source IN ('dock','slack','github'));
                ALTER TABLE threads ADD COLUMN custom_status TEXT;
                ALTER TABLE threads ADD COLUMN pulled_out_at REAL;
                ALTER TABLE messages ADD COLUMN requester_thread TEXT;
                ALTER TABLE messages ADD COLUMN block_rules TEXT;
                CREATE TABLE thread_labels(thread_id TEXT NOT NULL REFERENCES threads(id), label TEXT NOT NULL,
                    PRIMARY KEY(thread_id,label));
                CREATE TABLE source_links(source TEXT NOT NULL, key TEXT NOT NULL,
                    thread_id TEXT NOT NULL REFERENCES threads(id), state TEXT, PRIMARY KEY(source,key));
                CREATE TABLE source_seen(source TEXT NOT NULL, key TEXT NOT NULL, PRIMARY KEY(source,key));
                CREATE TABLE source_cursor(source TEXT NOT NULL, key TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY(source,key));
                CREATE TABLE block_todos(id TEXT PRIMARY KEY NOT NULL, thread_id TEXT NOT NULL REFERENCES threads(id),
                    text TEXT NOT NULL, status TEXT NOT NULL CHECK(status IN ('open','done')), created_at REAL NOT NULL, done_at REAL);
                UPDATE threads SET placement='slackDori', source='slack' WHERE id IN (SELECT thread_id FROM slack_threads);
                INSERT OR IGNORE INTO thread_labels SELECT thread_id, 'source:slack' FROM slack_threads;
                INSERT OR IGNORE INTO thread_labels SELECT thread_id, 'channel:' || channel_name FROM slack_threads;
                INSERT INTO schema_migrations VALUES (8);
                """)
        case 8: break
        case let version?: throw ThreadStoreError.unsupportedSchema(version)
        }
        try execute("COMMIT")
    }
}
