import DoriDockCore
import Foundation
import Testing

struct ThreadServiceTests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var paths: DockPaths { DockPaths(root: home) }
    private var lanes: URL { home.appendingPathComponent("state/lanes") }

    private func service(at seconds: Double = 100) throws -> ThreadService {
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~", stateDirOverride: "~/state")
        return try ThreadService(
            profile: profile, paths: paths, locations: ProfileLocations(homeDirectory: home.path),
            now: { Date(timeIntervalSince1970: seconds) }
        )
    }

    private func cleanUp() {
        do { try FileManager.default.removeItem(at: home) }
        catch { Issue.record(error) }
    }

    @Test(arguments: [false, true])
    func failedInboundLeavesNoLocalSendAndRetryStoresOnce(existingThread: Bool) throws {
        defer { cleanUp() }
        let app = try service()
        if existingThread { try app.reply(threadId: "existing", text: "Ready?") }
        let target = existingThread ? "existing" : nil
        let before = try app.store.threads()
        let history = try app.store.messages(threadId: "existing")
        let inbox = paths.inboundFile("work")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)

        #expect(throws: InboundError.self) { try app.send(text: "go", source: .text, threadId: target) }
        #expect(try app.store.threads() == before)
        #expect(try app.store.messages(threadId: "existing") == history)

        try FileManager.default.removeItem(at: inbox)
        let id = try app.send(text: "go", source: .text, threadId: target)
        #expect(try app.store.threads().map(\.id) == [id])
        #expect(try app.store.messages(threadId: id).filter { $0.role == .owner }.map(\.text) == ["go"])
        #expect(try String(contentsOf: inbox, encoding: .utf8).split(separator: "\n").count == 1)
    }

    @Test func malformedDockLaneIsReportedButForeignThreadsAreIgnored() throws {
        defer { cleanUp() }
        let app = try service()
        try lane("bad", thread: "dock:", status: "closed")
        try lane("foreign", thread: "other:t", status: "closed")
        let issues = try app.sync()
        try #require(issues.count == 1)
        guard case .lane("bad", let reason) = issues[0] else {
            Issue.record("Expected a lane error for bad")
            return
        }
        #expect(!reason.isEmpty)
        #expect(try app.store.threads().isEmpty)
    }

    @Test func unreadableCurrentJournalPreservesWaitingUntilRecovery() throws {
        defer { cleanUp() }
        let app = try service()
        try app.reply(threadId: "t", text: "Ready?")
        try lane("job", thread: "dock:t", status: "working", journal: "{")
        let issues = try app.sync()
        #expect(issues == [.journal(threadId: "t", error: .malformed(key: "job", line: 1))])
        #expect(try app.store.thread(id: "t")?.status == .waiting)
        try lane("job", thread: "dock:t", status: "working")
        #expect(try app.sync().isEmpty)
        #expect(try app.store.thread(id: "t")?.status == .working)
    }

    @Test func seenFinishIgnoresLaterActivityButNotAnotherCompletion() throws {
        defer { cleanUp() }
        let app = try service()
        try app.done(threadId: "t")
        try app.markSeen(threadId: "t")
        let later = try service(at: 200)
        try later.rename(threadId: "t", title: "Release")
        try later.done(threadId: "t", text: "More detail", laneKey: "job")
        try lane("job", thread: "dock:t", status: "closed")
        try later.sync()
        #expect(try !service(at: 300).pillState().finishedSinceLastSeen)
        try later.send(text: "again", source: .text, threadId: "t")
        try later.sync()
        #expect(try app.pillState().finishedSinceLastSeen)
    }

    @Test(arguments: [false, true])
    func evidenceIsSeparateWhetherClaimArrivesBeforeOrAfterImport(early: Bool) throws {
        defer { cleanUp() }
        let app = try service()
        let journal = """
        {"type":"report","key":"job","at":"1970-01-01T00:00:02Z","kind":"milestone","text":"built"}
        {"type":"report","key":"job","at":"1970-01-01T00:00:03Z","kind":"done","text":"ready"}
        """
        if !early {
            try lane("job", thread: "dock:t", status: "working", journal: journal)
            try app.sync()
        }
        try lane("job", thread: "dock:t", status: "verified-done", journal: journal, evidence: "build.log")
        try app.sync()
        try service(at: 200).sync()
        let messages = try app.store.messages(threadId: "t")
        #expect(messages.map(\.evidence) == [[], [], ["build.log"]])
        #expect(messages.last?.laneKey == "job")
    }

    private func lane(_ key: String, thread: String, status: String, journal: String = "", evidence: String? = nil) throws {
        let directory = lanes.appendingPathComponent(key)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let claim = evidence.map { #","claim":{"evidence":"\#($0)"}"# } ?? ""
        let record = """
        {"key":"\(key)","thread":"\(thread)","title":"Build","status":"\(status)",
         "session":"s1","openedAt":"1970-01-01T00:00:01Z"\(claim)}
        """
        try Data(record.utf8).write(to: lanes.appendingPathComponent("\(key).json"))
        try Data(journal.utf8).write(to: directory.appendingPathComponent("reports.jsonl"))
    }

    @Test func editedVoiceAndTextFollowUpShareOneConversationAndInbox() throws {
        defer { cleanUp() }
        let app = try service()
        let id = try app.send(text: "build", source: .voice, rawInput: "bill")
        try app.reply(threadId: "dock:\(id)", text: "Which target?")
        try app.send(text: "all", source: .text, threadId: "dock:\(id)")

        #expect(try app.store.threads().map(\.id) == [id])
        #expect(try app.store.thread(id: id)?.status == .working)
        let messages = try app.store.messages(threadId: id)
        #expect(messages.map(\.role) == [.owner, .dori, .owner])
        #expect(messages.map(\.source) == [.voice, .cli, .text])
        #expect(messages.map(\.rawInput) == ["bill", nil, "all"])
        let inbox = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        let prefix = "INBOUND dock work \(id) 1970-01-01T00:01:40Z owner "
        #expect(inbox == "\(prefix)\"build\" title=missing\n\(prefix)\"all\" title=missing\n")
    }

    @Test(arguments: ["", " \t\n"])
    func blankTitleRequestsNamingUntilRename(_ blank: String) throws {
        defer { cleanUp() }
        let app = try service()
        try app.reply(threadId: "t", text: "Ready?")
        try app.store.updateTitle(id: "t", title: blank)
        try app.send(text: "build", source: .text, threadId: "t")
        try app.rename(threadId: "t", title: "Release")
        try app.send(text: "ship", source: .text, threadId: "t")
        let inbox = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        let prefix = "INBOUND dock work t 1970-01-01T00:01:40Z owner "
        #expect(inbox == "\(prefix)\"build\" title=missing\n\(prefix)\"ship\"\n")
    }

    @Test func invalidSendsLeaveNoMessagesOrInbox() throws {
        defer { cleanUp() }
        let app = try service()
        #expect(throws: ThreadServiceError.emptyText) { try app.send(text: " \n\t", source: .voice) }
        #expect(throws: ThreadStoreError.missingThread("missing")) {
            try app.send(text: "more", source: .text, threadId: "missing")
        }
        #expect(throws: ThreadServiceError.invalidThread("slack:1")) {
            try app.reply(threadId: "slack:1", text: "foreign")
        }
        #expect(try app.store.threads().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: paths.inboundFile("work").path))
    }

    @Test(arguments: LaneRecord.Status.allCases)
    func sendingToExistingThreadReopensOnlyClosedLane(_ status: LaneRecord.Status) throws {
        defer { cleanUp() }
        let app = try service()
        try lane("job", thread: "dock:t", status: status.rawValue)
        try app.sync()
        try app.send(text: "again", source: .text, threadId: "t")
        let inbox = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        let suffix = status == .closed ? " reopen=job" : ""
        #expect(inbox == "INBOUND dock work t 1970-01-01T00:01:40Z owner \"again\"\(suffix) title=missing\n")
    }

    @Test func cliCanStartAndNameAConversationWithoutLosingWaitingStatus() throws {
        defer { cleanUp() }
        let cli = try service()
        try cli.reply(threadId: "dock:first", text: "Ready?", laneKey: "job")
        try cli.rename(threadId: "first", title: "Release")
        let app = try service(at: 200)
        try app.sync()
        let thread = try #require(try app.store.thread(id: "first"))
        #expect(thread.title == "Release")
        #expect(thread.status == .waiting)
        #expect(thread.lane?.laneKey == "job")
        let messages = try app.store.messages(threadId: "first")
        #expect(messages.map(\.role) == [.dori, .system])
        #expect(messages.map(\.text) == ["Ready?", "Dori named this thread \"Release\""])
    }

    @Test func pillCountsWorkingThreadsAndTracksUnseenFinishesIndividually() throws {
        defer { cleanUp() }
        let app = try service()
        let id = try app.send(text: "test", source: .text)
        try app.reply(threadId: "waiting", text: "Which?")
        try lane("job", thread: "dock:active", status: "working")
        try app.sync()
        #expect(try app.pillState().runningCount == 2)
        try app.markSeen(threadId: id)
        let cli = try service(at: 200)
        try cli.done(threadId: id)
        try cli.done(threadId: "dock:new", text: "Shipped", laneKey: "release")
        try cli.sync()
        #expect(try app.pillState().runningCount == 1)
        #expect(try app.store.messages(threadId: "new").map(\.text) == ["Shipped"])
        #expect(try app.store.messages(threadId: id).map(\.text) == ["test"])
        try cli.markSeen(threadId: "dock:new")
        #expect(try app.pillState().finishedSinceLastSeen)
        try cli.markSeen(threadId: id)
        #expect(try !app.pillState().finishedSinceLastSeen)
    }

    @Test func syncImportsEachReportOnceAndIsolatesDamagedLanes() throws {
        defer { cleanUp() }
        let app = try service()
        let journal = """
        {"type":"report","key":"job","at":"1970-01-01T00:00:02Z","kind":"milestone","text":"built"}
        {"type":"report","key":"job","at":"1970-01-01T00:00:02Z","kind":"question","text":"ship?"}
        """
        try lane("job", thread: "dock:t", status: "working", journal: journal)
        try lane("other", thread: "slack:t", status: "closed")
        try lane("bad", thread: "dock:b", status: "working", journal: "{")
        try Data("{".utf8).write(to: lanes.appendingPathComponent("broken.json"))

        let issues = try app.sync()
        try #require(issues.count == 2)
        guard case .lane("broken", _) = issues[0] else {
            Issue.record("Missing lane error")
            return
        }
        #expect(issues[1] == .journal(threadId: "b", error: .malformed(key: "bad", line: 1)))
        let before = try app.store.threads()
        #expect(before.map(\.id) == ["b", "t"])
        #expect(before.last?.status == .waiting)
        #expect(before.last?.lane == LaneLink(laneKey: "job", laneStatus: "working", session: "s1"))
        try service(at: 200).sync()
        #expect(try app.store.threads() == before)
        let messages = try app.store.messages(threadId: "t")
        #expect(messages.map(\.text) == ["built", "ship?"])
        #expect(messages.map(\.role) == [.lane, .lane])
        #expect(messages.last?.createdAt == Date(timeIntervalSince1970: 2))
    }

    @Test func verifiedCompletionCanRevertAndRepeatSyncDoesNotResignalSeenJob() throws {
        defer { cleanUp() }
        let app = try service()
        let id = try app.send(text: "build", source: .text)
        try lane("job", thread: "dock:\(id)", status: "verified-done")
        try app.sync()
        #expect(try app.pillState().finishedSinceLastSeen)
        try app.markSeen(threadId: id)
        let later = try service(at: 200)
        try later.sync()
        #expect(try !later.pillState().finishedSinceLastSeen)
        try lane("job", thread: "dock:\(id)", status: "not-done")
        try later.sync()
        #expect(try later.pillState().runningCount == 1)
    }
}
