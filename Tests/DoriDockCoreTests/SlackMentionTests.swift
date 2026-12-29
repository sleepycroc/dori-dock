import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func linkedService() async throws -> SlackService {
        profile.slack?.teamId = "T1"
        profile.slack?.ownerMention.ownerUserId = "U3"
        profile.slack?.ownerMention.enabled = true
        profile.slack?.sendAsOwner = true
        return try await service()
    }

    func question(_ text: String = "<@U3|lee> status?", ts: String = "10.1", user: String = "U1") throws -> SlackEvent {
        try event("""
            {"type":"message","channel_type":"channel","channel":"C1","user":"\(user)",
             "text":"\(text)","ts":"\(ts)","thread_ts":"10.1"}
            """)
    }

    func testNotifyRequiresNewOwnerResponseForEachQuestion() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(question())
        let store = app.threads.store
        let thread = try XCTUnwrap(store.threads().first)
        XCTAssertEqual(thread.title, "Sam mentioned Me in #dev")
        let request = try XCTUnwrap(store.messages(threadId: thread.id).first)
        XCTAssertEqual(request.text, "@Me status?")
        XCTAssertEqual(request.slackVia, .owner)
        XCTAssertEqual(request.slackMention, .personal)
        let args = ["reply", "--thread", thread.id, "--text", "Answer"]
        let denied = await command(args)
        XCTAssertEqual(denied.exitCode, 64)
        _ = try app.threads.send(text: "Answer it", source: .text, threadId: thread.id)
        let allowed = await command(args)
        XCTAssertEqual(allowed.exitCode, 0, allowed.stderr)
        try await app.ingest(question(ts: "12.0"))
        let again = await command(args)
        XCTAssertEqual(again.exitCode, 64)
        XCTAssertEqual(try store.messages(threadId: thread.id).map(\.role), [.requester, .owner, .dori, .requester])
        let posts = await transport.posts
        XCTAssertEqual(posts.map { $0["text"] }, ["Answer"])
    }

    func testTodoAllowedButNeverAsOwnerEvenWithUserToken() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(question("<@U3> deploy"))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .user, token: "xoxp-private")
        let args = ["reply", "--thread", id, "--text", "Passed on", "--todo", "Deploy"]
        let denied = await command(args + ["--as-owner"])
        XCTAssertEqual(denied.exitCode, 64)
        let accepted = await command(args)
        XCTAssertEqual(accepted.exitCode, 0, accepted.stderr)
        XCTAssertEqual(try store.slackTodos(threadId: id).map(\.text), ["Deploy"])
        let posts = await transport.posts
        XCTAssertEqual(posts.count, 1)
    }

    func testAnswerModeStaysOutOnlyAfterLatestSlackRequest() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.ownerMode.replyMode = .answerAndNotify
        let app = try await linkedService()
        try await app.ingest(question())
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        await transport.setReplies([
            #"{"type":"message","user":"U3","text":"done","ts":"11.0","thread_ts":"10.1"}"#,
        ])
        let args = ["reply", "--thread", id, "--text", "Answer"]
        let denied = await command(args)
        XCTAssertEqual(denied.exitCode, 64)
        XCTAssertEqual(try store.messages(threadId: id).count, 1)
        try await app.ingest(question(ts: "12.0"))
        let accepted = await command(args)
        XCTAssertEqual(accepted.exitCode, 0, accepted.stderr)
        let posts = await transport.posts
        XCTAssertEqual(posts, [["channel": "C1", "thread_ts": "10.1", "text": "Answer"]])
    }

    func testCombinedMentionStaysOutOnlyForLaterOwnerReplyWhenEnabled() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(question("<@U0> <@U3> status?", ts: "12.0"))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let args = ["reply", "--thread", id, "--text", "Answer"]
        await transport.setReplies([
            #"{"type":"message","user":"U3","text":"Answered","ts":"13.0","thread_ts":"10.1"}"#,
        ])
        let denied = await command(args)
        XCTAssertEqual(denied.exitCode, 64)
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
        XCTAssertEqual(try store.messages(threadId: id).map(\.role), [.requester])

        var config = try settings.load()
        config.profiles[0].slack?.ownerMode.stayOutWhenOwnerReplied = false
        try settings.save(config)
        let disabled = await command(args)
        XCTAssertEqual(disabled.exitCode, 0, disabled.stderr)

        config.profiles[0].slack?.ownerMode.stayOutWhenOwnerReplied = true
        try settings.save(config)
        try await app.ingest(question("<@U0> <@U3> update?", ts: "14.0"))
        let earlier = await command(args)
        XCTAssertEqual(earlier.exitCode, 0, earlier.stderr)
        let accepted = await transport.posts
        XCTAssertEqual(accepted.count, 2)
    }

    func testCombinedEventsProduceOneRequestAndOnlyAppCanAnswer() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let text = "<@U0|app> <@U3> question"
        let message = try question(text)
        let mention = try event("""
            {"type":"app_mention","channel":"C1","ts":"10.1","user":"U1","text":"\(text)"}
            """)
        async let first: Void = app.ingest(message)
        async let second: Void = app.ingest(mention)
        _ = try await (first, second)
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let messages = try store.messages(threadId: id)
        XCTAssertEqual(messages.map(\.slackVia), [.both])
        XCTAssertEqual(messages.map(\.text), ["@Me question"])
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .user, token: "xoxp-private")
        let args = ["reply", "--thread", id, "--text", "Answer"]
        let denied = await command(args + ["--as-owner"])
        XCTAssertEqual(denied.exitCode, 64)
        let accepted = await command(args)
        XCTAssertEqual(accepted.exitCode, 0)
        let posts = await transport.posts
        XCTAssertEqual(posts.count, 1)
    }

    func testFiltersAudienceAndOwnerAcrossLiveAndHistory() async throws {
        profile.slack?.whoCanAsk = .members
        profile.slack?.capabilities.ownerCommands.directMessage = false
        profile.slack?.capabilities.ownerCommands.appMention = false
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.ownerMention.ownerUserId = "U3"
        let app = try await service()
        let store = app.threads.store
        try await app.ingest(question())
        try await app.ingest(question("<@U0> hi", user: "U3"))
        try await app.ingest(event("""
            {"type":"message","channel_type":"im","channel":"D1","ts":"3","user":"U3","text":"hi"}
            """))
        XCTAssertTrue(try store.threads().isEmpty)
        profile.slack?.ownerMention.enabled = true
        profile.slack?.ownerMention.channels = .selected(["G2"])
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(question())
        profile.slack?.ownerMention.channels = .selected(["C1"])
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(question("<!here>"))
        try await app.ingest(question(user: "U2"))
        try await app.ingest(question("<@U30> <!subteam^S1>"))
        XCTAssertTrue(try store.threads().isEmpty)
        try store.advanceSlackCursor(channelId: "C1", ts: "9.0")
        try await transport.setMissed(#"{"type":"message","user":"U1","ts":"10.1","text":"<@U3> missed"}"#)
        try await app.catchUp()
        let id = try XCTUnwrap(store.threads().first?.id)
        XCTAssertEqual(try store.messages(threadId: id).map(\.slackVia), [.owner])
    }

    func testSelectedGroupTagsAndAppAliasAreClassifiedPerMessage() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.ownerMention.groups.here = true
        profile.slack?.ownerMention.groups.channel = true
        profile.slack?.ownerMention.groups.userGroups = ["S1"]
        let app = try await linkedService()
        let tags = ["<!here|here>", "<!channel>", "<!everyone|everyone>", "<!subteam^S1|devs>", "<!subteam^S1>",
                    "<!subteam^S11>", "<@U0|app> hello"]
        for (index, tag) in tags.enumerated() {
            try await app.ingest(question(tag, ts: "10.\(index + 1)"))
        }
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let messages = try store.messages(threadId: id)
        XCTAssertEqual(messages.map(\.slackMention), [.here, .channel, .channel, .group, .group, nil])
        XCTAssertEqual(messages.last?.slackVia, .app)
        XCTAssertEqual(messages.last?.text, "hello")
    }
}
