import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testFollowUpModesExcludeMentionsAndRoundTripThroughModeFiles() throws {
        var app = SlackMode()
        app.situation = .appMention
        app.replyMode = .answerAndNotify
        let defaults = SlackModeResolution([.ownerDefault, app], via: .followUp, channel: "C1")
        XCTAssertTrue(defaults.modes.isEmpty)
        XCTAssertEqual(defaults.replyMode, .notifyOnly)
        XCTAssertTrue(defaults.requiresOwnerResponse)
        XCTAssertTrue(defaults.stayOutWhenOwnerReplied)

        var follow = SlackMode()
        follow.name = "Thread answers"
        follow.when = "A requester follows up"
        follow.situation = try XCTUnwrap(SlackMode.Situation(rawValue: "threadFollowUp"))
        follow.replyMode = .answerAndNotify
        XCTAssertEqual(try SlackMode.imported(from: follow.exported()).situation, .threadFollowUp)
        var common = SlackMode()
        common.situation = .anySlack
        common.lookup = .knownContext
        let behavior = SlackModeResolution([.ownerDefault, app, follow, common], via: .followUp, channel: "C1")
        XCTAssertEqual(behavior.modes, [follow, common])
        XCTAssertFalse(behavior.requiresOwnerResponse)
        XCTAssertEqual(behavior.lookup, .knownContext)
        for via in [SlackVia.app, .owner, .both] {
            XCTAssertTrue(SlackModeResolution([follow], via: via, channel: "C1").modes.isEmpty)
        }
    }

    private func answeredThread(linked: Bool = true) async throws -> (SlackService, String) {
        profile.slack?.ownerMention.ownerUserId = linked ? "U3" : nil
        profile.slack?.sendAsOwner = true
        let app = try await service()
        try await app.ingest(question("<@U0> status?"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try await app.reply(.init(thread: id, text: "Ready", todo: nil, asOwner: false))
        return (app, id)
    }

    func testUntaggedReplyReusesThreadAndRequiresOwnerPermission() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        let followUp = try question("  When? 👍  ", ts: "12.000001")
        try await app.ingest(followUp)
        try await app.ingest(followUp)
        let store = app.threads.store
        XCTAssertEqual(try store.threads().map(\.id), [id])
        let messages = try store.messages(threadId: id)
        XCTAssertEqual(messages.map(\.role), [.requester, .dori, .requester])
        XCTAssertEqual(messages.last?.slackVia, .followUp)
        XCTAssertNil(messages.last?.slackMention)
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(log.count, 2)
        XCTAssertTrue(try XCTUnwrap(log.last).hasSuffix(#" slack "When? 👍" from=U1 channel=C1 via=follow-up"#))
        let policy = await command(["policy", "--thread", id])
        XCTAssertTrue(policy.stdout.contains("Via: followUp"))
        let args = ["reply", "--thread", id, "--text", "Tomorrow"]
        let denied = await command(args)
        XCTAssertTrue(denied.stderr.contains("Notify only"))
        let impersonation = await command(args + ["--todo", "Check", "--as-owner"])
        XCTAssertTrue(impersonation.stderr.contains("--as-owner"))
    }

    func testUnansweredThreadDoesNotForward() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(question("<@U0> status?"))
        try await app.ingest(question("When?", ts: "12.0"))
        XCTAssertFalse(try app.threads.store.hasSeenSlack(channelId: "C1", ts: "12.0"))
    }

    func testUnlinkedOwnerDisablesFollowUps() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread(linked: false)
        try await app.ingest(question("When?", ts: "12.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).count, 2)
    }

    func testExpiredFollowUpAndSubsequentChatterStayDropped() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        let late = try question("Too late", ts: "259211.000002")
        try await app.ingest(late)
        try await app.ingest(late)
        try await app.ingest(question("New question", ts: "259212.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).map(\.text), ["status?", "Ready"])
    }

    func testOwnerPostCannotAdvanceExpiredActivity() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        let store = app.threads.store
        let message = DockMessage(id: UUID().uuidString, threadId: id, role: .dori,
                                  text: "Owner", source: .slack, createdAt: Date())
        try store.recordSlackReply(message, todo: nil, post: .init(timestamp: "259212", asOwner: true))
        XCTAssertEqual(try store.readRows("SELECT last_activity_at FROM slack_threads", []) { $0.real(0) }, [11.000001])
    }

    func testOnlyAppPostRearmsExpiredFollowUps() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        try await app.ingest(question("<@U0> Again?", ts: "259212.0"))
        try await app.ingest(question("Still expired", ts: "259213.0"))
        await transport.advanceTo(259213)
        try await app.reply(.init(thread: id, text: "Ready again", todo: nil, asOwner: false))
        try await app.ingest(question("Rearmed", ts: "259215.0"))
        let messages = try app.threads.store.messages(threadId: id)
        XCTAssertEqual(messages.filter { $0.slackVia == .followUp }.map(\.text), ["Rearmed"])
    }

    func testIgnoredChatterKeepsThreeDayBoundaryWithoutMovingBackwards() async throws {
        profile.slack?.whoCanAsk = .members
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        try await app.ingest(question("Guest", ts: "200000.0", user: "U2"))
        try await app.ingest(question(":eyes:", ts: "13.0"))
        try await app.ingest(question("Still there?", ts: "459200.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).map(\.text), ["status?", "Ready", "Still there?"])
    }

    func testFollowUpsSkipOwnerBotsDeletedUsersGuestsAndEmojiOnly() async throws {
        profile.slack?.whoCanAsk = .members
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        for (i, user) in ["U3", "UBOT", "UOLD", "U2", "U0"].enumerated() {
            try await app.ingest(question("When?", ts: "12.\(i)", user: user))
        }
        for (i, text) in ["  ", ":wave: :+1::skin-tone-3:", "👨‍👩‍👧‍👦 👍🏽 🇰🇷", " :eyes: ❤️ 1️⃣"].enumerated() {
            try await app.ingest(question(text, ts: "13.\(i)"))
        }
        try await app.ingest(question("1", ts: "14.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).map(\.text), ["status?", "Ready", "1"])
    }

    func testFollowUpReplyCannotBypassOwnerTakeoverWithStayOutOff() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var mode = SlackMode()
        mode.name = "Answer follow-ups"
        mode.when = "A member follows up"
        mode.situation = .threadFollowUp
        mode.replyMode = .answerAndNotify
        mode.stayOutWhenOwnerReplied = false
        profile.slack?.modes.append(mode)
        let (app, id) = try await answeredThread()
        try await app.ingest(question("When?", ts: "12.0"))
        XCTAssertEqual(try app.threads.store.latestSlackRequest(threadId: id).via, .followUp)
        await transport.setReplies([#"{"type":"message","user":"U3","ts":"13.0","thread_ts":"10.1","text":"Done"}"#])
        let result = await command(["reply", "--thread", id, "--text", "Tomorrow"])
        XCTAssertEqual(result.exitCode, 64)
        XCTAssertTrue(result.stderr.contains("already replied"))
        let posts = await transport.posts
        XCTAssertEqual(posts.compactMap { $0["text"] }, ["Ready"])
    }

    func testOwnerReplyAfterFirstAppResponseStopsFollowUps() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        let owner = #"{"type":"message","user":"U3","ts":"11.5","thread_ts":"10.1","text":"Handled"}"#
        await transport.setReplies([owner])
        try await app.reply(.init(thread: id, text: "Another answer", todo: nil, asOwner: false))
        try await app.ingest(question("When?", ts: "13.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).map(\.role), [.requester, .dori, .dori])
    }

    func testTaggedThreadReplyDeduplicatesInEitherEventOrder() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        for (i, mentionFirst) in [true, false].enumerated() {
            let ts = "12.00000\(i)"
            let message = try question("<@U0> More?", ts: ts)
            let mention = try event("""
                {"type":"app_mention","channel":"C1","thread_ts":"10.1","ts":"\(ts)","user":"U1","text":"<@U0> More?"}
                """)
            for incoming in mentionFirst ? [mention, message] : [message, mention] {
                try await app.ingest(incoming)
            }
        }
        let messages = try app.threads.store.messages(threadId: id)
        XCTAssertEqual(messages.map(\.slackVia), [.app, nil, .app, .app])
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(log.count, 3)
        XCTAssertTrue(log.suffix(2).allSatisfy { $0.hasSuffix(#" slack "More?" from=U1 channel=C1"#) })
    }

    func testOwnerReplyBeforeFirstAppResponseStopsFollowUps() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        await transport.setReplies([#"{"type":"message","user":"U3","ts":"10.5","thread_ts":"10.1","text":"Looking"}"#])
        try await app.ingest(question("When?", ts: "12.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).map(\.text), ["status?", "Ready"])
    }

    func testOwnerAuthoredRootDoesNotBlockFollowUps() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        await transport.setRootUser("U3")
        let app = try await linkedService()
        try await app.ingest(question("<@U0> status?", ts: "10.7"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try await app.reply(.init(thread: id, text: "Ready", todo: nil, asOwner: false))
        try await app.ingest(question("When?", ts: "12.0"))
        XCTAssertEqual(try app.threads.store.messages(threadId: id).last?.slackVia, .followUp)
    }

    func testCatchUpDoesNotInventPlainThreadRepliesFromChannelHistory() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        try await transport.setMissed(#"{"type":"message","user":"U1","ts":"12.0","thread_ts":"10.1","text":"When?"}"#)
        try await app.catchUp()
        XCTAssertEqual(try app.threads.store.messages(threadId: id).map(\.text), ["status?", "Ready"])
        let thread = try await api.history(.init(channel: "C1", thread: "10.1"), token: "xoxb-private")
        XCTAssertEqual(thread.map(\.ts), ["10.1", "11.000001", "12.0"])
    }

    func testChannelHistoryIncludesThreadBroadcast() async throws {
        try await transport.setMissed("""
            {"type":"message","subtype":"thread_broadcast","user":"U1","ts":"12.0","thread_ts":"10.1","text":"News"}
            """)
        let history = try await api.history(.init(channel: "C1"), token: "xoxb-private")
        XCTAssertEqual(history.map(\.subtype), ["thread_broadcast"])
    }

    func testLiveFollowUpRedactsSlackToken() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let (app, id) = try await answeredThread()
        try await app.ingest(question("xoxb-fake", ts: "12.0"))
        let message = try XCTUnwrap(app.threads.store.messages(threadId: id).last)
        XCTAssertEqual(message.slackVia, .followUp)
        XCTAssertEqual(message.text, "[redacted]")
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8)
        XCTAssertFalse(log.contains("xoxb-fake"))
    }
}
