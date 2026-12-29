import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testReplyAndDoneRedactBeforeMirroringOnlyInSlackLinkedThreads() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let store = app.threads.store
        let owner = try XCTUnwrap(store.slackThreads().first { $0.origin == .owner })
        let cli = DockCLI(paths: paths)
        let marker = "  private xoxb-inert-marker\nwith spacing  "
        for id in [owner.threadId, "local"] {
            let route = ["--dori", "a", "--thread", id]
            for action in ["reply", "done"] {
                let result = cli.run([action] + route + ["--text", marker])
                XCTAssertEqual(result.exitCode, 0)
            }
            let linked = id == owner.threadId
            let expected = linked ? "[redacted]" : marker
            let rows = try store.messages(threadId: id).filter { $0.role == .dori && $0.source == .cli }
            XCTAssertEqual(rows.count, 2)
            XCTAssertTrue(rows.allSatisfy { $0.text.utf8.elementsEqual(expected.utf8) }, "Stored CLI reply and done")
            let history = cli.run(["history"] + route)
            XCTAssertEqual(history.exitCode, 0)
            XCTAssertEqual(SlackContent.containsToken(history.stdout), !linked, "History before listener delivery")
            let json = String(decoding: try JSONEncoder().encode(expected), as: UTF8.self)
            XCTAssertEqual(history.stdout.split(separator: "\n").filter { $0.hasSuffix(" dori \(json)") }.count, 2)
        }
        try await app.mirrorReplies()
        let ledger = try store.readRows("""
            SELECT m.text, p.text FROM messages m JOIN slack_posts p ON p.message_id=m.id WHERE m.thread_id=?
            """, [.text(owner.threadId)]) { $0.text(0) == "[redacted]" && $0.text(1) == "[redacted]" }
        XCTAssertEqual(ledger, [true, true])
        let posts = await transport.posts
        XCTAssertEqual(posts.count, 2)
        XCTAssertTrue(posts.allSatisfy { $0["text"] == "[redacted]" && $0["thread_ts"] == owner.threadTs })
    }

    func testSlackSentinelNeverReachesWebAPIOrSlackStorage() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let store = app.threads.store
        try await app.ingest(ownerDM())
        let owner = try XCTUnwrap(store.slackThreads().first?.threadId)
        let marker = "private xoxb-inert-sentinel"
        try app.threads.reply(threadId: owner, text: marker)
        try await app.mirrorReplies()
        try await app.ingest(event())
        let request = try XCTUnwrap(store.slackThreads().first { $0.origin == .request })
        try await app.reply(.init(thread: request.threadId, text: marker, todo: marker, asOwner: false))
        let posts = await transport.posts
        XCTAssertEqual(posts.filter { $0["text"] == "[redacted]" }.count, 2, "Sanitized transmissions")
        let ledger = try store.readRows("SELECT text FROM slack_posts", []) { $0.text(0) }
        XCTAssertEqual(ledger.filter { $0 == "[redacted]" }.count, 2, "Sanitized ledger entries")
        XCTAssertTrue(try store.messages(threadId: request.threadId).last?.text == "[redacted]")
        XCTAssertTrue(try store.slackTodos(threadId: request.threadId).first?.text == "[redacted]")
        let dock = try app.threads.send(text: "Post", source: .text)
        _ = try await app.publish(.init(thread: dock, channel: "C1", text: marker, asOwner: false))
        let posted = try XCTUnwrap(store.appPosts(thread: dock, limit: 1).first)
        XCTAssertTrue(posted.text == "[redacted]")
        try await app.edit(thread: dock, key: .id(posted.id), text: marker)
        let sent = await transport.posts
        let edited = await transport.updates
        XCTAssertTrue(sent.last?["text"] == "[redacted]")
        XCTAssertTrue(edited.last?["text"] == "[redacted]")
        XCTAssertTrue(try store.appPosts(thread: dock, limit: 1).first?.text == "[redacted]")
    }

    func testLegacyTokenInOwnerRulesDoesNotBlockEitherProfilesPolicyOrSurviveSave() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let sentinel = "xoxb-legacy-sentinel"
        profile.slack?.ownerMention.enabled = true
        profile.slack?.ownerMention.ownerUserId = "U3"
        var other = profile
        other.id = "b"
        other.configPath = "~/other.json"
        other.slack?.ownerMode.does = "Keep this rule."
        let legacy = DockSettings(profiles: [profile, other])
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
        var profiles = try XCTUnwrap(json["profiles"] as? [[String: Any]])
        var slack = try XCTUnwrap(profiles[0]["slack"] as? [String: Any])
        slack.removeValue(forKey: "modes")
        slack["ownerMention"] = ["enabled": true, "ownerUserId": "U3", "rules": "Private: \(sentinel)"]
        profiles[0]["slack"] = slack
        json["profiles"] = profiles
        try JSONSerialization.data(withJSONObject: json).write(to: paths.settingsFile)

        let cli = DockCLI(paths: paths)
        for id in ["b", "a"] {
            let result = await cli.execute(["slack", "policy", "--dori", id], api: api)
            XCTAssertEqual(result.exitCode, 0, result.stderr)
            XCTAssertFalse((result.stdout + result.stderr).contains(sentinel))
            XCTAssertEqual(result.stdout.contains("Keep this rule."), id == "b")
        }
        let loaded = try settings.load()
        XCTAssertEqual(loaded.profiles.map { $0.slack?.ownerMode.does }, ["", "Keep this rule."])
        try settings.save(loaded)
        let disk = try String(contentsOf: paths.settingsFile, encoding: .utf8)
        XCTAssertFalse(disk.contains(sentinel))
    }

    func testEchoedTokenShapesStayOutOfSettingsAndStatus() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .bot, token: "xoxb-private")
        await transport.respond(to: "xoxb-private", with: """
            {"ok":true,"team_id":"T1","user_id":"U0","api_app_id":"A1",
             "team":"Home xoxb-private","user":"Agent xapp-unrelated"}
            """)
        let result = await command(["status"])
        let disk = try String(contentsOf: paths.settingsFile, encoding: .utf8)
        XCTAssertFalse(disk.contains("xoxb-"))
        XCTAssertFalse((result.stdout + result.stderr).contains("xapp-"))
        XCTAssertFalse((result.stdout + result.stderr).contains("xoxb-"))
    }

    func testRequesterTokenShapesNeverReachHistoryOrInbound() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        try await app.ingest(event("""
            {"type":"app_mention","channel":"C1","ts":"1","user":"U1","text":"<@U0> xoxs-sensitive"}
            """))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let message = try XCTUnwrap(store.messages(threadId: id).first)
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8)
        XCTAssertFalse(message.text.contains("xoxs-"))
        XCTAssertFalse(log.contains("xoxs-"))
    }
}
