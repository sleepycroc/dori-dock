import SQLite3
import XCTest
@testable import DoriDockCore

final class SlackMigrationTests: XCTestCase {
    func testV2HistorySurvivesAndNewSlackTablesAreWritable() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.profileDirectory("a"), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(paths.storeFile("a").path, &db), SQLITE_OK)
            defer { sqlite3_close_v2(db) }
            let fixture = """
                CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY);
                INSERT INTO schema_migrations VALUES (1),(2);
                CREATE TABLE threads(id TEXT PRIMARY KEY,title,status,created_at,updated_at,lane_key,lane_status,
                                     lane_session,last_seen_at,finished_at);
                CREATE TABLE messages(id TEXT PRIMARY KEY,thread_id,role,text,raw_input,source,created_at,lane_key,evidence);
                INSERT INTO threads VALUES ('old','Release','done',1,2,NULL,NULL,NULL,NULL,2);
                INSERT INTO messages VALUES ('m','old','owner','Keep this',NULL,'text',1,NULL,'[]');
                """
            XCTAssertEqual(sqlite3_exec(db, fixture, nil, nil, nil), SQLITE_OK)
        }
        let store = try ThreadStore(profileId: "a", paths: paths)
        XCTAssertEqual(try store.thread(id: "old")?.finishedAt, Date(timeIntervalSinceReferenceDate: 2))
        XCTAssertEqual(try store.messages(threadId: "old").first?.text, "Keep this")
        try store.advanceSlackCursor(channelId: "C1", ts: "10.0")
        try store.advanceSlackCursor(channelId: "C1", ts: "9.0")
        XCTAssertEqual(try store.slackCursor(channelId: "C1"), "10.0")
        XCTAssertTrue(try store.slackThreads().isEmpty)
        XCTAssertTrue(try store.slackTodos(threadId: "old").isEmpty)
        XCTAssertFalse(try store.hasSeenSlack(channelId: "C1", ts: "10.0"))
    }
}
