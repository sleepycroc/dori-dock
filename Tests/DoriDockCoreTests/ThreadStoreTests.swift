import DoriDockCore
import Foundation
import SQLite3
import Testing

final class ThreadStoreTests {
    private let profile = UUID().uuidString.lowercased()
    private let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private let start = Date(timeIntervalSinceReferenceDate: 100.125)
    private let later = Date(timeIntervalSinceReferenceDate: 200.25)

    deinit {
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
                                  updatedAt: later, lane: lane, lastSeenAt: seen)
        #expect(try reopened.thread(id: "t") == expected)
        #expect(try reopened.messages(threadId: "t") == [report])
    }

    @Test func openConnectionsSeeEachOthersChangesInActivityOrder() throws {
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

    @Test func concurrentImportsAcrossConnectionsInsertExactlyOnce() async throws {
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

    @Test func repeatedOpenRecordsOnlyVersionOneAtProfilePath() throws {
        for _ in 0..<3 { _ = try open() }

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let file = paths.storeFile(profile)
        try #require(sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let sql = "SELECT version FROM schema_migrations"
        try #require(sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK)
        try #require(sqlite3_step(statement) == SQLITE_ROW)
        #expect(sqlite3_column_int(statement, 0) == 1)
        #expect(sqlite3_step(statement) == SQLITE_DONE)
    }
}
