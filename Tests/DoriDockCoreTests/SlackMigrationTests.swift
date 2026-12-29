import SQLite3
import XCTest
@testable import DoriDockCore

final class SlackMigrationTests: XCTestCase {
    func testWorkProfilePreservesBehaviorWithoutWritingLegacyFlag() throws {
        var expected = SlackSettings(appName: "App", ownerName: "Me")
        expected.teamId = "T1"
        expected.teamName = "Work"
        expected.appId = "A1"
        expected.botUserId = "U1"
        expected.whoCanAsk = .membersAndGuests
        expected.sharing.nextSteps = false
        expected.readScope = .invitedChannelsOnly
        expected.catchUpWhenOffline = false
        expected.ownerMention.ownerUserId = "U2"
        expected.ownerMention.enabled = true
        expected.ownerMode.does = "Check releases"
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(expected)) as? [String: Any])
        json.removeValue(forKey: "capabilities")
        json["allowWorkRequests"] = true
        let result = try JSONDecoder().decode(SlackSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(result, expected)
        let encoded = try JSONEncoder().encode(result)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("allowWorkRequests"))
        XCTAssertEqual(try JSONDecoder().decode(SlackSettings.self, from: encoded), expected)
    }

    func testLegacyDeclineAndPartialCapabilities() throws {
        let fields = #""appName":"App","ownerName":"Me","allowWorkRequests":false"#
        let legacy = try JSONDecoder().decode(SlackSettings.self, from: Data("{\(fields)}".utf8))
        XCTAssertEqual(legacy.whoCanAsk, .members)
        XCTAssertEqual(legacy.capabilities.requests.defaultAction, .decline)
        let json = #"{\#(fields),"capabilities":{"ownerCommands":{},"requests":{"defaultAction":"now"}}}"#
        var current = try JSONDecoder().decode(SlackSettings.self, from: Data(json.utf8))
        current.allowWorkRequests = true
        XCTAssertEqual(current.capabilities.requests.defaultAction, .now)
        current.allowWorkRequests = false
        XCTAssertFalse(current.allowWorkRequests)
        current.allowWorkRequests = true
        XCTAssertEqual(current.capabilities, SlackCapabilities())
    }

    func testSlackRequestsKeepTheirOwnAuthorsAfterReopen() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        do {
            let store = try ThreadStore(profileId: "a", paths: paths)
            for (index, name) in ["Sam", "Taylor", "xoxb-secret"].enumerated() {
                let link = SlackThread(threadId: "t\(index)", teamId: "T1", channelId: "C1", channelName: "dev",
                                       threadTs: "10.1", requesterId: "U\(index + 1)", requesterName: name,
                                       permalink: "", createdAt: Date(timeIntervalSinceReferenceDate: Double(index)))
                try store.recordSlackRequest(.init(link: link, ts: "10.\(index + 1)", text: "Status?")) { _ in }
            }
        }
        let reopened = try ThreadStore(profileId: "a", paths: paths)
        let messages = try reopened.messages(threadId: "t0")
        XCTAssertEqual(messages.map { $0.slackAuthor?.userId }, ["U1", "U2", "U3"])
        XCTAssertEqual(messages.map { $0.slackAuthor?.userName }, ["Sam", "Taylor", "[redacted]"])
        XCTAssertEqual(try reopened.slackThread(threadId: "t0")?.requesterName, "Sam")
    }

    func testV3SlackHistorySurvivesAuthorMigration() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.profileDirectory("a"), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(paths.storeFile("a").path, &db), SQLITE_OK)
            defer { sqlite3_close_v2(db) }
            let fixture = """
                CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY);
                INSERT INTO schema_migrations VALUES (1),(2),(3);
                CREATE TABLE threads(id TEXT PRIMARY KEY);
                INSERT INTO threads VALUES ('t');
                CREATE TABLE messages(id TEXT PRIMARY KEY,thread_id,role,text,raw_input,source,created_at,lane_key,evidence);
                INSERT INTO messages VALUES ('m','t','requester','Keep this',NULL,'slack',1,NULL,'[]');
                CREATE TABLE slack_threads(thread_id TEXT PRIMARY KEY,team_id,channel_id,channel_name,thread_ts,
                                           requester_id,requester_name,permalink,created_at);
                INSERT INTO slack_threads VALUES ('t','T1','C1','dev','10.1','U1','Sam','',1);
                """
            XCTAssertEqual(sqlite3_exec(db, fixture, nil, nil, nil), SQLITE_OK)
        }
        let store = try ThreadStore(profileId: "a", paths: paths)
        let messages = try store.messages(threadId: "t")
        XCTAssertEqual(messages.map(\.text), ["Keep this"])
        XCTAssertNil(messages.first?.slackAuthor)
        XCTAssertEqual(try store.slackThread(threadId: "t")?.requesterName, "Sam")
        XCTAssertEqual(try store.slackThread(threadId: "t")?.origin, .request)
        XCTAssertEqual(try store.readRows("SELECT max(version) FROM schema_migrations", []) { $0.text(0) }, ["8"])
    }

    func testV4KeepsAuthorAndAddsNullableMentionMetadata() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.profileDirectory("a"), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(paths.storeFile("a").path, &db), SQLITE_OK)
            defer { sqlite3_close_v2(db) }
            let fixture = """
                CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY);
                INSERT INTO schema_migrations VALUES (1),(2),(3),(4);
                CREATE TABLE threads(id TEXT PRIMARY KEY);
                INSERT INTO threads VALUES ('t');
                CREATE TABLE slack_threads(thread_id TEXT PRIMARY KEY, channel_id TEXT, channel_name TEXT);
                CREATE TABLE messages(id TEXT PRIMARY KEY,thread_id,role,text,raw_input,source,created_at,lane_key,evidence,
                                      slack_user_id,slack_user_name);
                INSERT INTO messages VALUES ('m','t','requester','Keep this',NULL,'slack',1,NULL,'[]','U1','Sam');
                """
            XCTAssertEqual(sqlite3_exec(db, fixture, nil, nil, nil), SQLITE_OK)
        }
        let store = try ThreadStore(profileId: "a", paths: paths)
        let old = try XCTUnwrap(store.messages(threadId: "t").first)
        XCTAssertEqual(old.slackAuthor?.userName, "Sam")
        XCTAssertNil(old.slackVia)
        XCTAssertNil(old.slackMention)
        XCTAssertEqual(try store.readRows("SELECT max(version) FROM schema_migrations", []) { $0.text(0) }, ["8"])
    }

    func testV5PreservesRoutesAndBackfillsFirstReplyAndLatestSlackActivity() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try FileManager.default.createDirectory(at: paths.profileDirectory("a"), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            XCTAssertEqual(sqlite3_open(paths.storeFile("a").path, &db), SQLITE_OK)
            defer { sqlite3_close_v2(db) }
            let fixture = """
                CREATE TABLE schema_migrations(version INTEGER PRIMARY KEY);
                INSERT INTO schema_migrations VALUES (5);
                CREATE TABLE slack_threads(thread_id TEXT PRIMARY KEY, channel_id TEXT);
                INSERT INTO slack_threads VALUES ('t','C1');
                INSERT INTO slack_threads VALUES ('mixed','C2'),('unknown','C3'),('app','C4'),('owner','C5');
                ALTER TABLE slack_threads ADD COLUMN channel_name TEXT DEFAULT 'dev';
                CREATE TABLE threads(id TEXT PRIMARY KEY);
                INSERT INTO threads SELECT thread_id FROM slack_threads;
                CREATE TABLE messages(id TEXT PRIMARY KEY,thread_id,role,text,raw_input,source,created_at,lane_key,evidence,
                    slack_user_id,slack_user_name,slack_via TEXT CHECK(slack_via IN ('app','owner','both')),slack_mention);
                INSERT INTO messages VALUES
                    ('a','t','dori','First',NULL,'slack',10,NULL,'[]',NULL,NULL,NULL,NULL),
                    ('b','t','dori','Second',NULL,'slack',20,NULL,'[]',NULL,NULL,NULL,NULL),
                    ('slack:C1:978307230.5','t','requester','More',NULL,'slack',40,NULL,'[]','U1','Sam','both','here'),
                    ('c','t','dori','Local',NULL,'cli',50,NULL,'[]',NULL,NULL,NULL,NULL);
                INSERT INTO messages(id,thread_id,role,text,source,created_at,evidence,slack_via) VALUES
                    ('m1','mixed','requester','Ask','slack',1,'[]','app'),
                    ('m2','mixed','requester','Ask','slack',2,'[]','owner'),
                    ('u1','unknown','requester','Ask','slack',1,'[]',NULL),
                    ('a1','app','requester','Ask','slack',1,'[]','app'),
                    ('o1','owner','requester','Ask','slack',1,'[]','owner');
                INSERT INTO messages(id,thread_id,role,text,source,created_at,evidence)
                    SELECT channel_id,thread_id,'dori','Sent','slack',10,'[]' FROM slack_threads WHERE thread_id != 't';
                """
            XCTAssertEqual(sqlite3_exec(db, fixture, nil, nil, nil), SQLITE_OK)
        }
        let store = try ThreadStore(profileId: "a", paths: paths)
        let messages = try store.messages(threadId: "t")
        XCTAssertEqual(messages.map(\.text), ["First", "Second", "More", "Local"])
        XCTAssertEqual(messages[2].slackVia, .both)
        XCTAssertEqual(messages[2].slackMention, .here)
        let times = try store.readRows("""
            SELECT thread_id, app_replied_at, last_activity_at FROM slack_threads ORDER BY channel_id
            """, []) {
            [$0.text(0), $0.text(1), $0.text(2)]
        }
        XCTAssertEqual(times, [
            ["t", "978307210.0", "978307230.5"], ["mixed", nil, "978307210.0"],
            ["unknown", nil, "978307210.0"], ["app", nil, "978307210.0"], ["owner", "978307210.0", "978307210.0"],
        ])
        XCTAssertTrue(try store.write("UPDATE messages SET slack_via = 'followUp' WHERE id = 'a'", []))
    }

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
