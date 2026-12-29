import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func ownerDM(_ ts: String = "3.000010") throws -> SlackEvent {
        try event(#"{"type":"message","channel_type":"im","channel":"D1","ts":"\#(ts)","user":"U3","text":"go wym"}"#)
    }

    func testLinkedOwnerUsesOnlyDockGrammarAndDeduplicatesEyes() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let store = app.threads.store
        try await app.ingest(ownerDM())
        try await app.ingest(ownerDM())
        let link = try XCTUnwrap(store.slackThreads().first)
        XCTAssertEqual(link.origin, .owner)
        XCTAssertEqual(link.channelId, "D1")
        XCTAssertEqual(link.threadTs, "3.000010")
        XCTAssertNil(try store.thread(id: link.threadId)?.title)
        let message = try XCTUnwrap(store.messages(threadId: link.threadId).first)
        XCTAssertEqual(message.id, "slack:D1:3.000010")
        XCTAssertEqual(message.role, .owner)
        XCTAssertEqual(message.slackVia, .ownerCommand)
        XCTAssertThrowsError(try InboundLine(doriId: "a", message: message).encoded())
        let prefix = "INBOUND dock a \(link.threadId) \(message.createdAt.ISO8601Format())"
        let line = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8)
        XCTAssertEqual(line, prefix + " owner \"go wym\" skill=wym title=missing\n")
        let eyes = await transport.reactions
        XCTAssertEqual(eyes, [["name": "eyes", "channel": "D1", "timestamp": "3.000010"]])
    }

    func testLiveControlsSurviveBindAndOwnerThreadRepliesReopen() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(question("plain", user: "U3"))
        XCTAssertTrue(try app.threads.store.threads().isEmpty)
        try await app.ingest(question("<@U0> go", user: "U3"))
        let thread = try XCTUnwrap(app.threads.store.threads().first)
        try app.threads.store.updateLane(id: thread.id, lane: .init(laneKey: "lane1", laneStatus: "closed"))
        try app.threads.rename(threadId: thread.id, title: "Work")
        profile.slack?.capabilities.ownerCommands.untaggedChannel = true
        profile.slack?.capabilities.receipt = false
        profile.slack?.readScope = .invitedChannelsOnly
        try settings.save(.init(profiles: [profile]))
        try app.account.bind(app.identity)
        try await app.ingest(ownerDM())
        try await app.ingest(question("again", ts: "11.1", user: "U3"))
        let lines = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines.first?.hasSuffix(" owner \"go\" title=missing"), true)
        XCTAssertEqual(lines.last?.hasSuffix(" owner \"again\" reopen=lane1"), true)
        let eyes = await transport.reactions
        XCTAssertEqual(eyes.count, 1)
    }

    func testUnlinkedDMAndOtherAppsAreRequestsEvenWhenReceiptFails() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        await transport.fail("reactions.add", code: "missing_scope")
        try await app.ingest(ownerDM())
        try await app.ingest(question("<@U0> guest", ts: "4.1", user: "U2"))
        try await app.ingest(question("<@U0> other", ts: "5.1", user: "UOTHER"))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let raw = """
        {"type":"events_api","envelope_id":"123","payload":{"type":"event_callback","team_id":"T1","api_app_id":"A1",
        "event":{"type":"message","channel_type":"channel","channel":"C1","ts":"6.1","subtype":"bot_message",
        "text":"<@U0> hello","bot_id":"B2","bot_profile":{"app_id":"A2","name":"Helper"}}}}
        """
        let envelope = try decoder.decode(SocketEnvelope.self, from: Data(raw.utf8))
        let bot = try XCTUnwrap(envelope.event(for: app.identity))
        profile.slack?.whoCanAsk = .members
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(bot)
        XCTAssertFalse(try app.threads.store.hasSeenSlack(channelId: "C1", ts: "6.1"))
        profile.slack?.whoCanAsk = .everyone
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(bot)
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8)
        XCTAssertTrue(log.contains(" slack \"go wym\" from=U3 channel=D1"))
        XCTAssertTrue(log.contains(" slack \"hello\" from=B2 channel=C1"))
        let eyes = await transport.reactions
        XCTAssertEqual(eyes.compactMap { $0["timestamp"] }, ["3.000010", "4.1", "5.1", "6.1"])
    }

    func testSelfUpdatesAndAppAuthoredOwnerEventsNeverEnterDock() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        for fields in [#""user":"U0""#, #""bot_id":"B1""#, #""bot_id":"B2","bot_profile":{"app_id":"A1"}"#,
                       #""app_id":"A1","user":"U1""#, #""user":"U3","app_id":"A2""#, #""user":"U3","bot_id":"B2""#,
                       #""user":"U1","subtype":"thread_broadcast""#] {
            try await app.ingest(event(#"{"type":"message","channel":"C1","ts":"7.1","text":"<@U0> go",\#(fields)}"#))
        }
        XCTAssertTrue(try app.threads.store.threads().isEmpty)
    }

    func testMutationEnvelopesCarryOriginalMessageAndNeverTriggerDelivery() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        struct Mutation: Decodable {
            struct Message: Decodable { let ts, text, user: String }
            let subtype: String
            let message, previousMessage: Message?
            let deletedTs: String?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let previous = #"{"type":"message","user":"U3","ts":"1700000000.000001","text":"<@U0> original"}"#
        let changed = """
            {"type":"message","channel":"C1","channel_type":"channel","hidden":true,
             "subtype":"message_changed","ts":"1700000001.000002","previous_message":\(previous),
             "message":{"type":"message","user":"U3","ts":"1700000000.000001","text":"<@U0> edited",
                        "edited":{"user":"U3","ts":"1700000001.000001"}}}
            """
        let deleted = """
            {"type":"message","channel":"C1","channel_type":"channel","hidden":true,
             "subtype":"message_deleted","ts":"1700000002.000002","previous_message":\(previous),
             "deleted_ts":"1700000000.000001"}
            """
        for json in [changed, deleted] {
            let mutation = try decoder.decode(Mutation.self, from: Data(json.utf8))
            XCTAssertNotNil(mutation.previousMessage, mutation.subtype)
            if mutation.subtype == "message_changed" {
                XCTAssertNotNil(mutation.message)
                XCTAssertEqual(mutation.message?.ts, mutation.previousMessage?.ts)
            } else {
                XCTAssertNotNil(mutation.deletedTs)
                XCTAssertEqual(mutation.deletedTs, mutation.previousMessage?.ts)
            }
            let incoming = try event(json)
            XCTAssertNil(incoming.user)
            XCTAssertNil(incoming.text)
            try await app.ingest(incoming)
        }
        XCTAssertTrue(try app.threads.store.threads().isEmpty)
        let reactions = await transport.reactions
        XCTAssertTrue(reactions.isEmpty)
    }

    func testMirrorOnlyFollowsLatestOwnerSlackInputAcrossListeners() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        try app.threads.reply(threadId: id, text: "hi")
        try app.threads.reply(threadId: "local", text: "local")
        try await app.ingest(question())
        let request = try XCTUnwrap(store.slackThreads().first { $0.origin == .request })
        try app.threads.reply(threadId: request.threadId, text: "private")
        let second = try await SlackService(account: app.account, api: api)
        async let a: Void = app.mirrorReplies()
        async let b: Void = second.mirrorReplies()
        _ = try await (a, b)
        try await app.ingest(ownerDM("11.000001"))
        try app.threads.send(text: "dock", source: .text, threadId: id)
        try app.threads.done(threadId: id, text: "not mirrored")
        try await app.mirrorReplies()
        let posts = await transport.posts
        XCTAssertEqual(posts, [["thread_ts": "3.000010", "text": "hi", "channel": "D1"]])
        XCTAssertTrue(try store.hasSlackPost(channel: "D1", ts: "11.000001"))
        XCTAssertEqual(try store.threads().count, 3)
    }

    func testTransientMirrorRetriesButPermanentFailureLeavesOneNote() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try app.threads.done(threadId: id, text: "done")
        for code in ["rate_limited", "missing_scope", "missing_scope"] {
            await transport.fail("chat.postMessage", code: code)
            try await app.mirrorReplies()
        }
        let posts = await transport.posts
        XCTAssertEqual(posts.count, 2)
        let notes = try app.threads.store.messages(threadId: id).filter { $0.role == .system }
        XCTAssertEqual(notes.map(\.text), ["Slack reply failed: missing_scope"])
    }
}
