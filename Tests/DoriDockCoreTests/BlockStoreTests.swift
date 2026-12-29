import SQLite3
import XCTest
@testable import DoriDockCore

final class BlockStoreTests: XCTestCase {
    func testVersionSevenPreservesHistoryAndLabelsOnlyLinkedThreads() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.profileDirectory("a"), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(paths.storeFile("a").path, &db), SQLITE_OK)
            defer { sqlite3_close_v2(db) }
            let fixture = """
                CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY);
                INSERT INTO schema_migrations VALUES(7);
                CREATE TABLE threads(id TEXT PRIMARY KEY,title,status,created_at,updated_at,lane_key,lane_status,
                                     lane_session,last_seen_at,finished_at);
                INSERT INTO threads(id,status,created_at,updated_at) VALUES ('x','working',1,2),('y','done',2,3);
                CREATE TABLE slack_threads(thread_id TEXT PRIMARY KEY,channel_name TEXT);
                INSERT INTO slack_threads VALUES('y','dev');
                CREATE TABLE messages(id TEXT PRIMARY KEY,thread_id,text);
                INSERT INTO messages VALUES('m','x','Keep');
                CREATE TABLE slack_todos(id TEXT PRIMARY KEY);
                INSERT INTO slack_todos VALUES('t');
                CREATE TABLE slack_posts(id TEXT PRIMARY KEY);
                INSERT INTO slack_posts VALUES('p');
                """
            XCTAssertEqual(sqlite3_exec(db, fixture, nil, nil, nil), SQLITE_OK)
        }
        let store = try ThreadStore(profileId: "a", paths: paths)
        for table in ["messages", "slack_threads", "slack_todos", "slack_posts"] {
            XCTAssertEqual(try store.readRows("SELECT count(*) FROM \(table)", []) { $0.text(0) }, ["1"])
        }
        let threads = try store.threads()
        XCTAssertEqual(threads.map(\.placement), [.slackDori, .main])
        XCTAssertEqual(threads.map(\.source), [.slack, .dock])
        XCTAssertEqual(threads.map(\.labels), [["channel:dev", "source:slack"], []])
        XCTAssertEqual(try store.readRows("PRAGMA integrity_check", []) { $0.text(0) }, ["ok"])
        try store.setCustomStatus(threadId: "y", statusId: "review")
        try store.setPlacement(threadId: "y", .main)
        XCTAssertEqual(try store.thread(id: "y")?.customStatus, "review")
        XCTAssertEqual(try store.thread(id: "y")?.placement, .main)
        try store.setCustomStatus(threadId: "y", statusId: nil)
        XCTAssertNil(try store.thread(id: "y")?.customStatus)
    }
}
