import DoriDockCore
import Foundation
import SQLite3
import Testing

struct ThreadStoreTests {
    private let profile = UUID().uuidString.lowercased()
    private let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let start = Date(timeIntervalSinceReferenceDate: 100.125)
    private let later = Date(timeIntervalSinceReferenceDate: 200.25)

    private func cleanUp() {
        do {
            try FileManager.default.removeItem(at: paths.root)
        } catch {
            Issue.record(error)
        }
    }

    private func open() throws -> ThreadStore {
        try ThreadStore(profileId: profile, paths: paths)
    }

    private var thread: DockThread {
        DockThread(id: "t", createdAt: start, updatedAt: start)
    }

    private var report: DockMessage {
        DockMessage(id: "report", threadId: "t", role: .lane, text: "it's ready\0✓", rawInput: "original",
                    source: .cli, createdAt: later, laneKey: "job", evidence: ["a,b", "\"quoted\""])
    }

    @Test func reopenPreservesMessagesAndEditedMetadata() throws {
        defer { cleanUp() }
        let lane = LaneLink(laneKey: "job", laneStatus: "verified-done", session: "session")
        let seen = later.addingTimeInterval(1)
        do {
            let store = try open()
            try store.createThread(thread)
            try store.updateTitle(id: "t", title: "Review", at: start)
            try store.updateLane(id: "t", lane: lane, at: start)
            try store.updateStatus(id: "t", status: .done, at: start)
            try store.appendMessage(report)
            try store.markSeen(id: "t", at: seen)
        }

        let reopened = try open()
        let expected = DockThread(id: "t", title: "Review", status: .done, createdAt: start,
                                  updatedAt: later, lane: lane, lastSeenAt: seen, finishedAt: start)
        #expect(try reopened.thread(id: "t") == expected)
        #expect(try reopened.messages(threadId: "t") == [report])
    }

    @Test func openConnectionsSeeEachOthersChangesInActivityOrder() throws {
        defer { cleanUp() }
        let app = try open()
        let cli = try open()
        try app.createThread(thread)
        let middle = start.addingTimeInterval(1)
        try app.createThread(DockThread(id: "other", createdAt: middle, updatedAt: middle))
        #expect(try cli.threads().map(\.id) == ["other", "t"])

        try cli.appendMessage(report)
        let early = DockMessage(id: "first", threadId: "t", role: .owner, text: "hi", source: .voice, createdAt: start)
        try cli.appendMessage(early)

        #expect(try app.threads().map(\.id) == ["t", "other"])
        #expect(try app.messages(threadId: "t") == [early, report])
        #expect(try app.messages(threadId: "other").isEmpty)
    }

    @Test func appReadsCommittedMessagesWhileCLIWrites() async throws {
        defer { cleanUp() }
        let cli = try open()
        let app = try open()
        try cli.createThread(thread)
        let expected = (1...64).map { index in
            DockMessage(id: "m\(index)", threadId: "t", role: .dori, text: "reply \(index)",
                        source: .cli, createdAt: start.addingTimeInterval(Double(index)))
        }

        // Bound each batch so reads are interleaved with writes even on a serial executor.
        for offset in stride(from: 0, to: expected.count, by: 8) {
            let batch = expected.dropFirst(offset).prefix(8)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    for message in batch {
                        try cli.appendMessage(message)
                    }
                }
                for _ in batch {
                    group.addTask {
                        let threads = try app.threads()
                        let messages = try app.messages(threadId: "t")
                        #expect(threads.map(\.id) == ["t"])
                        #expect((offset...offset + batch.count).contains(messages.count))
                        #expect(messages == Array(expected.prefix(messages.count)))
                    }
                }
                try await group.waitForAll()
            }
        }
        #expect(try app.messages(threadId: "t") == expected)
        #expect(try app.threads().first?.updatedAt == expected.last?.createdAt)
    }

    @Test func concurrentImportsAcrossConnectionsInsertExactlyOnce() async throws {
        defer { cleanUp() }
        let app = try open()
        let cli = try open()
        try app.createThread(thread)
        let message = report
        let inserted = try await withThrowingTaskGroup(of: Bool.self) { group in
            for store in [app, cli, app, cli] {
                group.addTask { try store.appendMessage(message) }
            }
            return try await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(inserted == 1)
        #expect(try app.messages(threadId: "t") == [message])
    }

    @Test func orphanMessageFailsWithForeignKeyConstraint() throws {
        defer { cleanUp() }
        let store = try open()
        do {
            try store.appendMessage(report)
            Issue.record("Accepted an orphan message")
        } catch ThreadStoreError.sqlite(let code, _) {
            // SQLITE_CONSTRAINT_FOREIGNKEY is a compound C macro.
            #expect(code == SQLITE_CONSTRAINT | (3 << 8))
        }
        #expect(try !store.hasMessage(id: report.id))
    }

    @Test func reimportDoesNotOverwriteOrBumpActivity() throws {
        defer { cleanUp() }
        let store = try open()
        try store.createThread(thread)
        try store.appendMessage(report)
        var duplicate = report
        duplicate.text = "replacement"
        duplicate.createdAt = later.addingTimeInterval(10)

        #expect(try !store.appendMessage(duplicate))
        #expect(try store.hasMessage(id: report.id))
        #expect(try store.messages(threadId: "t") == [report])
        #expect(try store.thread(id: "t")?.updatedAt == later)
    }

    @Test func writeNotifiesActiveProfileObserverAfterCommit() throws {
        defer { cleanUp() }
        let store = try open()
        let reader = try open()
        let queue = DispatchQueue(label: profile)
        let received = DispatchSemaphore(value: 0)
        let cancelled = try StoreNotifier.observe(profileId: profile, queue: queue) {
            Issue.record("Cancelled observer received a change")
        }
        cancelled.cancel()
        let token = try StoreNotifier.observe(profileId: profile, queue: queue) {
            do {
                #expect(try reader.thread(id: "t") != nil)
            } catch {
                Issue.record(error)
            }
            received.signal()
        }
        defer { token.cancel() }

        try store.createThread(thread)
        #expect(received.wait(timeout: .now() + 3) == .success)
    }

    @Test func upgradeFromVersionOnePreservesThreadsAndMessages() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: paths.profileDirectory(profile), withIntermediateDirectories: true)
        do {
            var db: OpaquePointer?
            try #require(sqlite3_open(paths.storeFile(profile).path, &db) == SQLITE_OK)
            defer { #expect(sqlite3_close_v2(db) == SQLITE_OK) }
            let fixture = """
                CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY);
                INSERT INTO schema_migrations VALUES (1);
                CREATE TABLE threads (
                    id TEXT PRIMARY KEY NOT NULL, title TEXT, status TEXT NOT NULL,
                    created_at REAL NOT NULL, updated_at REAL NOT NULL, lane_key TEXT,
                    lane_status TEXT, lane_session TEXT, last_seen_at REAL
                );
                CREATE TABLE messages (
                    id TEXT PRIMARY KEY NOT NULL, thread_id TEXT NOT NULL REFERENCES threads(id),
                    role TEXT NOT NULL, text TEXT NOT NULL, raw_input TEXT, source TEXT NOT NULL,
                    created_at REAL NOT NULL, lane_key TEXT, evidence TEXT NOT NULL CHECK(json_valid(evidence))
                );
                INSERT INTO threads VALUES ('t','Release','done',100.125,200.25,NULL,NULL,NULL,100.125);
                INSERT INTO messages VALUES ('m','t','dori','Ready',NULL,'cli',200.25,NULL,'[]');
                """
            try #require(sqlite3_exec(db, fixture, nil, nil, nil) == SQLITE_OK)
        }
        let upgraded = try open()
        let expected = DockThread(id: "t", title: "Release", status: .done, createdAt: start,
                                  updatedAt: later, lastSeenAt: start)
        #expect(try upgraded.thread(id: "t") == expected)
        #expect(try upgraded.messages(threadId: "t") == [
            DockMessage(id: "m", threadId: "t", role: .dori, text: "Ready", source: .cli, createdAt: later)
        ])
        try upgraded.updateStatus(id: "t", status: .working, at: later)
        try upgraded.updateStatus(id: "t", status: .done, at: later)
        #expect(try open().threads().first?.finishedAt == later)
    }

    @Test func finishTimeSurvivesRepeatedDoneAndClearsWhenReopened() throws {
        defer { cleanUp() }
        let store = try open()
        var completed = thread
        completed.status = .done
        completed.finishedAt = start
        try store.createThread(completed)
        let other = try open()
        #expect(try other.thread(id: "t") == completed)
        try other.updateStatus(id: "t", status: .done, at: later)
        #expect(try store.thread(id: "t")?.finishedAt == start)
        try other.updateStatus(id: "t", status: .waiting, at: later)
        let reopened = try #require(try store.thread(id: "t"))
        #expect(reopened.status == .waiting)
        #expect(reopened.finishedAt == nil)
    }

    @Test func legacyThreadDecodesWithoutFinishTime() throws {
        let json = #"{"id":"t","status":"working","createdAt":100.125,"updatedAt":100.125}"#
        #expect(try JSONDecoder().decode(DockThread.self, from: Data(json.utf8)) == thread)
    }

    @Test func repeatedOpenPreservesWALAndRecordsEachMigrationOnce() throws {
        defer { cleanUp() }
        for _ in 0..<3 { _ = try open() }

        var db: OpaquePointer?
        defer { #expect(sqlite3_close_v2(db) == SQLITE_OK) }
        let file = paths.storeFile(profile)
        try #require(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "SELECT version, journal_mode FROM schema_migrations CROSS JOIN pragma_journal_mode ORDER BY version"
        try #require(sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 1)
        let mode = try #require(sqlite3_column_text(statement, 1))
        #expect(String(cString: mode) == "wal")
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 2)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 3)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 4)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 5)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 6)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 7)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 8)
        #expect(sqlite3_step(statement) == SQLITE_DONE)
    }
}
