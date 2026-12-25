import DoriDockCore
import Foundation
import SQLite3
import Testing

struct APICommandTests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let id = UUID().uuidString.lowercased()
    private var paths: DockPaths { DockPaths(root: home) }
    private var cli: DockCLI { DockCLI(paths: paths) }
    private var profile: DoriProfile {
        DoriProfile(id: id, name: "Work", workingDirectory: home.path,
                    configPath: home.path + "/config.json", stateDirOverride: home.path + "/state")
    }

    init() throws {
        try SettingsStore(paths: paths, locations: .init()).save(DockSettings(profiles: [profile]))
    }

    private func cleanUp() {
        do { try FileManager.default.removeItem(at: home) }
        catch { Issue.record(error) }
    }

    private typealias Object = [String: Any]

    private func decode(_ line: String) throws -> Object {
        let result = try #require(try JSONSerialization.jsonObject(with: Data(line.utf8)) as? Object)
        #expect(result["api"] as? Int == 1)
        return result
    }

    private func api(_ command: String, _ args: String...) throws -> Object {
        let result = cli.run(["api", command, "--dori", id] + args)
        try #require(result.exitCode == 0, "\(result.stderr)")
        #expect(result.stderr.isEmpty)
        return try decode(result.stdout)
    }

    @Test func profilesExposeOnlyPublicFieldsAndUseAppSelection() throws {
        defer { cleanUp() }
        let result = try decode(cli.run(["api", "profiles"]).stdout)
        let profiles = try #require(result["profiles"] as? [Object])
        try #require(profiles.count == 1)
        #expect(profiles[0] as NSDictionary == ["id": id, "name": "Work", "selected": true] as NSDictionary)
        let version = try decode(cli.run(["api", "version"]).stdout)
        #expect(version["app"] as? String == DoriDock.version)
    }

    @Test func threadsCombineTitleSearchAndStatusAndMarkSeenReturnsUpdatedThread() throws {
        defer { cleanUp() }
        let service = try ThreadService(profile: profile, paths: paths)
        try service.done(threadId: "a")
        try service.rename(threadId: "a", title: "Café")
        try service.done(threadId: "b")
        try service.reply(threadId: "c", text: "Ready?")
        try service.rename(threadId: "c", title: "Cafe")
        let result = try api("threads", "--query", " CAFE ", "--status", "done")
        let threads = try #require(result["threads"] as? [Object])
        #expect(threads.compactMap { $0["id"] as? String } == ["a"])
        #expect(threads.first?["unseenDone"] as? Bool == true)
        let seen = try api("mark-seen", "--thread", "dock:a")
        let thread = try #require(seen["thread"] as? Object)
        #expect(thread["unseenDone"] as? Bool == false)
        #expect(try service.store.thread(id: "a")?.lastSeenAt != nil)
    }

    @Test func voiceCopiesInlineAndAppendedFilesAndRetainsMissingCopySegments() throws {
        defer { cleanUp() }
        let a = home.appendingPathComponent("first.png")
        let b = home.appendingPathComponent("second file.png")
        try Data([1]).write(to: a)
        try Data([2]).write(to: b)
        let sent = try api("send", "--attach", a.path, "--attach", b.path, "--source", "voice",
                           "--text", "before {attach:2} after /missing-plain-text")
        let target = try #require(sent["threadId"] as? String)
        let history = try api("messages", "--thread", target, "--limit", "1")
        let message = try #require((history["messages"] as? [Object])?.first)
        #expect(message["source"] as? String == "voice")
        #expect(message["id"] as? String == sent["messageId"] as? String)
        let parts = try #require(message["segments"] as? [Object])
        #expect(parts.compactMap { $0["type"] as? String } == ["text", "file", "text", "file"])
        #expect(parts.compactMap { $0["text"] as? String } == ["before ", " after /missing-plain-text\n"])
        let copies = parts.compactMap { $0["path"] as? String }
        try #require(copies.count == 2)
        #expect(copies.allSatisfy { $0.hasPrefix(paths.attachmentsDirectory(id).path + "/") })
        #expect(try copies.map { try Data(contentsOf: URL(fileURLWithPath: $0)) } == [Data([2]), Data([1])])
        try FileManager.default.removeItem(atPath: copies[0])
        let refreshed = try api("messages", "--thread", "dock:" + target)
        let latest = try #require((refreshed["messages"] as? [Object])?.first)
        let updated = try #require(latest["segments"] as? [Object])
        #expect(updated.compactMap { $0["exists"] as? Bool } == [false, true])
        #expect(updated.compactMap { $0["path"] as? String } == copies)
    }

    @Test(arguments: ["photo.png", "project plan.pdf"])
    func managedCopyWinsOverTrailingProseAndPunctuation(filename: String) throws {
        defer { cleanUp() }
        let source = home.appendingPathComponent(filename)
        try Data([1]).write(to: source)
        let sent = try api("send", "--text", "{attach:1} is ready", "--attach", source.path)
        let target = try #require(sent["threadId"] as? String)
        let directory = paths.attachmentsDirectory(id)
        let folder = try #require(try FileManager.default.contentsOfDirectory(atPath: directory.path).first)
        let path = directory.appendingPathComponent(folder).appendingPathComponent(filename).path
        let service = try ThreadService(profile: profile, paths: paths)
        try service.reply(threadId: target, text: path)
        try service.reply(threadId: target, text: "\(path) is ready")
        try service.reply(threadId: target, text: "See \(path).")
        for exists in [true, false] {
            if !exists { try FileManager.default.removeItem(atPath: path) }
            let messages = try #require(try api("messages", "--thread", target)["messages"] as? [Object])
            try #require(messages.count == 4)
            let file: Object = ["type": "file", "path": path, "exists": exists]
            let ready = [file, ["type": "text", "text": " is ready"]] as NSArray
            let punctuated = [["type": "text", "text": "See "], file, ["type": "text", "text": "."]] as NSArray
            let expected: [NSArray] = [ready, [file] as NSArray, ready, punctuated]
            #expect(messages.compactMap { $0["segments"] as? NSArray } == expected)
        }
    }

    private func sql(_ statement: String) throws {
        var db: OpaquePointer?
        try #require(sqlite3_open(paths.storeFile(id).path, &db) == SQLITE_OK)
        defer { #expect(sqlite3_close_v2(db) == SQLITE_OK) }
        try #require(sqlite3_exec(db, statement, nil, nil, nil) == SQLITE_OK)
    }

    @Test func syncReadsWinningInsertInsteadOfReplacingItsTitleAndFinish() throws {
        defer { cleanUp() }
        _ = try ThreadStore(profileId: id, paths: paths)
        let lanes = home.appendingPathComponent("state/lanes")
        try FileManager.default.createDirectory(at: lanes.appendingPathComponent("job"), withIntermediateDirectories: true)
        let lane = """
        {"key":"job","thread":"dock:t","title":"Build","status":"closed","session":"s1","openedAt":"1970-01-01T00:00:01Z"}
        """
        try Data(lane.utf8).write(to: lanes.appendingPathComponent("job.json"))
        try Data().write(to: lanes.appendingPathComponent("job/reports.jsonl"))
        // Force another insert exactly between the existence check and the outer INSERT.
        try sql("""
            CREATE TRIGGER race BEFORE INSERT ON threads WHEN NEW.title IS NULL BEGIN
              INSERT INTO threads(id,title,status,created_at,updated_at,finished_at) VALUES('t','Winner','done',1,2,2);
            END;
            """)
        let result = try api("threads")
        let threads = try #require(result["threads"] as? [Object])
        #expect(threads.compactMap { $0["title"] as? String } == ["Winner"])
        #expect(threads.first?["laneStatus"] as? String == "closed")
        let store = try ThreadStore(profileId: id, paths: paths)
        #expect(try store.thread(id: "t")?.finishedAt == Date(timeIntervalSinceReferenceDate: 2))
    }

    @Test(arguments: [false, true])
    func concurrentAndRepeatedSendsDeliverOneLineAndOneMessage(mixedCase: Bool) async throws {
        defer { cleanUp() }
        let key = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let args = ["api", "send", "--dori", id, "--text", "hi", "--message-id", key]
        let client = cli
        async let first = client.run(args)
        async let second = client.run(args.dropLast() + [mixedCase ? key.uppercased() : key])
        let results = await [first, second]
        for result in results + [client.run(args)] {
            try #require(result.exitCode == 0, "\(result.stderr)")
            let response = try decode(result.stdout)
            #expect(response["threadId"] as? String == key)
            #expect(response["messageId"] as? String == key)
        }
        let log = try String(contentsOf: paths.inboundFile(id), encoding: .utf8)
        #expect(log.split(separator: "\n").count == 1)
        let store = try ThreadStore(profileId: id, paths: paths)
        #expect(try store.messages(threadId: key).map(\.id) == [key])
    }

    @Test(arguments: [false, true])
    func retryAfterStoreFailureRestoresDeliveredMessageWithoutRedelivery(mixedCase: Bool) throws {
        defer { cleanUp() }
        let store = try ThreadStore(profileId: id, paths: paths)
        try sql("CREATE TRIGGER fail BEFORE INSERT ON messages BEGIN SELECT RAISE(ABORT,'interrupted'); END;")
        let key = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
        let failed = cli.run(["api", "send", "--dori", id, "--text", "original", "--message-id", key])
        try #require(failed.exitCode == 1)
        let original = try String(contentsOf: paths.inboundFile(id), encoding: .utf8)
        #expect(original.split(separator: "\n").count == 1)
        #expect(try !store.hasMessage(id: key))
        try sql("DROP TRIGGER fail")
        for _ in 0..<2 {
            let retry = try api("send", "--text", "retry", "--message-id", mixedCase ? key.uppercased() : key)
            #expect(retry["messageId"] as? String == key)
            #expect(retry["threadId"] as? String == key)
        }
        #expect(try store.messages(threadId: key).map(\.text) == ["original"])
        #expect(try String(contentsOf: paths.inboundFile(id), encoding: .utf8) == original)
    }

    @Test func omoRetryUsesOriginalKeyAndRepairsHistoryWithoutCallingOmo() throws {
        defer { cleanUp() }
        var lead = profile
        lead.delivery = .omoThread(thread: "lead")
        try SettingsStore(paths: paths, locations: .init()).save(DockSettings(profiles: [lead]))
        let store = try ThreadStore(profileId: id, paths: paths)
        let key = UUID().uuidString
        let args = ["api", "send", "--dori", id, "--text", "go", "--message-id", key]
        let offline = DockCLI(paths: paths, omo: OmoClient(executable: nil))
        let rejected = try decode(offline.run(args).stderr)
        #expect((rejected["error"] as? Object)?["code"] as? String == "delivery")
        try sql("CREATE TRIGGER fail BEFORE INSERT ON messages BEGIN SELECT RAISE(ABORT,'interrupted'); END;")
        let omo = try FakeOmo()
        defer { omo.remove() }
        let result = DockCLI(paths: paths, omo: omo.client).run(args)
        #expect(result.exitCode == 1)
        #expect(try omo.arguments()?[7] == key.lowercased())
        try sql("DROP TRIGGER fail")
        #expect(offline.run(args).exitCode == 0)
        #expect(try store.messages(threadId: key.lowercased()).map(\.id) == [key.lowercased()])
    }

    @Test func watchSkipsPriorFinishesAndEmitsOneDoneThenSeenChange() async throws {
        defer { cleanUp() }
        let service = try ThreadService(profile: profile, paths: paths)
        try service.done(threadId: "old")
        let target = try service.send(text: "go", source: .text)
        let (lines, output) = AsyncStream.makeStream(of: String.self)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { output.finish() }
        let watch = Task.detached {
            defer { output.finish() }
            let result = cli.run(["api", "watch", "--dori", id, "--interval", "0.05"]) { line in
                output.yield(line)
            }
            #expect(result.exitCode == 0)
        }
        defer { watch.cancel() }
        var events: [String] = []
        for await line in lines {
            let object = try decode(line)
            let event = try #require(object["event"] as? String)
            events.append(event)
            if event == "ready" {
                try service.done(threadId: target)
                continue
            }
            let thread = try #require(object["thread"] as? Object)
            #expect(thread["id"] as? String == target)
            if event == "thread.done" {
                try service.done(threadId: target)
                try service.markSeen(threadId: target)
            }
            if thread["lastSeenAt"] is String { watch.cancel() }
        }
        watch.cancel()
        await watch.value
        #expect(events == ["ready", "thread.changed", "thread.done", "thread.changed"])
    }

    @Test func errorsAreJSONOnStderrWithUsageAndRuntimeExitCodes() throws {
        defer { cleanUp() }
        for (args, code, exit) in [
            (["send"], "usage", 64), (["send", "--text", "{attach:1}"], "usage", 64),
            (["send", "--text", "hello", "--message-id", "invalid"], "usage", 64),
            (["messages", "--thread", "missing"], "not_found", 1), (["watch", "--interval", "nan"], "usage", 64),
        ] {
            let result = cli.run(["api"] + args + ["--dori", id])
            #expect(result.stdout.isEmpty)
            #expect(result.exitCode == Int32(exit))
            let object = try decode(result.stderr)
            #expect((object["error"] as? Object)?["code"] as? String == code)
        }
    }
}
