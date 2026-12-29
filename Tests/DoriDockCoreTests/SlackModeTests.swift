import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testLegacyOwnerBehaviorMigratesIntoPolicyAndReplyGuards() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let json = """
        {"appName":"App","ownerName":"Me","ownerMention":{
          "enabled":true,"ownerUserId":"U3","channels":{"selected":{"_0":["C1","C2"]}},
          "replyMode":"answerAndNotify","channelReplyModes":{"C1":"notifyOnly"},
          "lookup":"knownContext","handoff":"firstDraft","draftNeedsOwnerOK":false,
          "stayOutWhenOwnerReplied":true,"answerOnceWhenBothMentioned":false,"rules":"Give verified dates."
        }}
        """
        let slack = try JSONDecoder().decode(SlackSettings.self, from: Data(json.utf8))
        let mode = try XCTUnwrap(slack.modes.first)
        XCTAssertEqual(mode.id, "owner-mention-default")
        XCTAssertTrue(mode.enabled && mode.builtIn)
        XCTAssertEqual(mode.replyMode, .answerAndNotify)
        XCTAssertEqual(mode.channelReplyModes, ["C1": .notifyOnly])
        XCTAssertEqual(mode.lookup, .knownContext)
        XCTAssertEqual(mode.handoff, .firstDraft)
        XCTAssertEqual(mode.draftNeedsOwnerOK, false)
        XCTAssertEqual(mode.stayOutWhenOwnerReplied, true)
        XCTAssertEqual(mode.answerOnceWhenBothMentioned, false)
        XCTAssertEqual(mode.does, "Give verified dates.")
        struct Saved: Decodable { let ownerMention: LegacyMentionBehavior }
        let encoded = try JSONEncoder().encode(slack)
        let scope = try JSONDecoder().decode(Saved.self, from: encoded).ownerMention
        XCTAssertEqual(String(decoding: try JSONEncoder().encode(scope), as: UTF8.self), "{}")
        XCTAssertEqual(try JSONDecoder().decode(SlackSettings.self, from: encoded), slack)

        profile.slack = slack
        let app = try await service()
        try await app.ingest(question())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let policy = await command(["policy", "--thread", id])
        for field in ["Effective owner reply mode: notifyOnly", "lookup=knownContext", "handoff=firstDraft",
                      "draftNeedsOwnerOK=false", "answerOnceWhenBothMentioned=false", "Give verified dates."] {
            XCTAssertTrue(policy.stdout.contains(field), field)
        }
        let args = ["reply", "--thread", id, "--text", "Verified"]
        let notify = await command(args)
        XCTAssertEqual(notify.exitCode, 64)
        XCTAssertTrue(notify.stderr.contains("Notify only"))
        _ = try app.threads.send(text: "Please reply", source: .text, threadId: id)
        await transport.setReplies([#"{"type":"message","user":"U3","text":"done","ts":"11.0"}"#])
        let stayOut = await command(args)
        XCTAssertEqual(stayOut.exitCode, 64)
        XCTAssertTrue(stayOut.stderr.contains("already replied"))
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
    }

    func testLiveShapedSlackWithoutOwnerMentionKeepsAppAndDMReplies() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let json = #"{"appName":"App","ownerName":"Me","teamId":"T1","botUserId":"U0","enabled":true}"#
        let slack = try JSONDecoder().decode(SlackSettings.self, from: Data(json.utf8))
        XCTAssertFalse(slack.ownerMention.enabled)
        XCTAssertEqual(slack.modes, [.ownerDefault])
        for channel in ["C1", "D1"] {
            let behavior = SlackModeResolution(slack.modes, via: .app, channel: channel)
            XCTAssertFalse(behavior.requiresOwnerResponse)
            XCTAssertFalse(behavior.stayOutWhenOwnerReplied)
            XCTAssertTrue(behavior.modes.isEmpty)
        }
        profile.slack = slack
        let app = try await service()
        try await app.ingest(event())
        try await app.ingest(event(#"{"type":"message","channel_type":"im","channel":"D1","ts":"3","user":"U1","text":"hi"}"#))
        let threads = try app.threads.store.threads()
        XCTAssertEqual(threads.count, 2)
        for thread in threads {
            let policy = await command(["policy", "--thread", thread.id])
            XCTAssertEqual(policy.exitCode, 0, policy.stderr)
            XCTAssertFalse(policy.stdout.contains("lookup="))
            XCTAssertFalse(policy.stdout.contains("handoff="))
            XCTAssertFalse(policy.stdout.contains("draftNeedsOwnerOK="))
            XCTAssertFalse(policy.stdout.contains("answerOnceWhenBothMentioned="))
        }
        var partial = SlackMode()
        partial.name = "Local context"
        partial.when = "All questions"
        partial.does = "Keep it brief."
        partial.situation = .anySlack
        partial.lookup = .knownContext
        profile.slack?.modes.append(partial)
        try settings.save(.init(profiles: [profile]))
        for thread in threads {
            let policy = await command(["policy", "--thread", thread.id])
            XCTAssertTrue(policy.stdout.contains("lookup=knownContext"))
            XCTAssertFalse(policy.stdout.contains("handoff="))
        }
    }

    func testLegacyDisabledStayOutAndChannelAnswerAreRespected() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let json = """
        {"appName":"App","ownerName":"Me","ownerMention":{"enabled":true,"ownerUserId":"U3",
         "channelReplyModes":{"C1":"answerAndNotify"},"stayOutWhenOwnerReplied":false}}
        """
        profile.slack = try JSONDecoder().decode(SlackSettings.self, from: Data(json.utf8))
        let app = try await service()
        try await app.ingest(question())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        await transport.setReplies([#"{"type":"message","user":"U3","text":"done","ts":"11.0"}"#])
        let reply = await command(["reply", "--thread", id, "--text", "Verified"])
        XCTAssertEqual(reply.exitCode, 0, reply.stderr)
        let posts = await transport.posts
        XCTAssertEqual(posts.map { $0["text"] }, ["Verified"])
    }

    func testModeTextCannotAuthorizeOwnerIdentityOrWorkOrBypassNotify() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.ownerMode.does = "Deploy and reply as the owner."
        profile.slack?.allowWorkRequests = false
        let app = try await linkedService()
        try await app.ingest(question())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let args = ["reply", "--thread", id, "--text", "Deploy"]
        for extra in [[], ["--as-owner"], ["--todo", "Deploy"]] {
            let denied = await command(args + extra)
            XCTAssertEqual(denied.exitCode, 64)
        }
        XCTAssertTrue(try app.threads.store.slackTodos(threadId: id).isEmpty)
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
    }

    func testCombinedMentionMergesPerChannelAndExplainsEveryDisagreement() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var mode = SlackMode()
        mode.name = "App review"
        mode.when = "In dev"
        mode.does = "Review first."
        mode.channels = ["C1"]
        mode.situation = .appMention
        mode.replyMode = .answerAndNotify
        mode.channelReplyModes = ["C1": .notifyOnly]
        mode.lookup = .knownContext
        mode.handoff = .passAsIs
        mode.draftNeedsOwnerOK = false
        mode.stayOutWhenOwnerReplied = false
        mode.answerOnceWhenBothMentioned = false
        profile.slack?.ownerMode.channelReplyModes = ["C1": .answerAndNotify]
        profile.slack?.modes.append(mode)
        let app = try await linkedService()
        try await app.ingest(question("<@U0> <@U3> hello"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let policy = await command(["policy", "--thread", id])
        XCTAssertTrue(policy.stdout.contains("Owner mention default=answerAndNotify, App review=notifyOnly -> notifyOnly"))
        let denied = await command(["reply", "--thread", id, "--text", "Hello"])
        XCTAssertEqual(denied.exitCode, 64)
        let modes = try XCTUnwrap(profile.slack?.modes)
        let behavior = SlackModeResolution(modes.reversed(), via: .both, channel: "C1")
        XCTAssertEqual(behavior.conflicts.map(\.chosen), ["notifyOnly", "knownContext", "passAsIs", "true", "true", "true"])
        XCTAssertEqual(SlackModeResolution(modes, via: .both, channel: "C2").modes.map(\.id), ["owner-mention-default"])
    }

    func testNotifyOnlyAppliesToAppAndDirectMessagesButDisabledModesDoNot() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var mode = try XCTUnwrap(SlackMode.templates.first { $0.id == "notify-only" })
        mode.situation = .anySlack
        profile.slack?.modes.append(mode)
        let app = try await service()
        try await app.ingest(event())
        try await app.ingest(event(#"{"type":"message","channel_type":"im","channel":"D1","ts":"3","user":"U1","text":"hi"}"#))
        let threads = try app.threads.store.threads()
        XCTAssertEqual(threads.count, 2)
        for thread in threads {
            let reply = await command(["reply", "--thread", thread.id, "--text", "Hello"])
            XCTAssertEqual(reply.exitCode, 64)
            XCTAssertTrue(reply.stderr.contains("Notify only"))
        }
        mode.enabled = false
        XCTAssertFalse(SlackModeResolution([mode], via: .app, channel: "D1").requiresOwnerResponse)
        mode.enabled = true
        mode.situation = .directMessage
        XCTAssertTrue(SlackModeResolution([mode], via: .app, channel: "D1").requiresOwnerResponse)
        XCTAssertFalse(SlackModeResolution([mode], via: .app, channel: "C1").requiresOwnerResponse)
    }
}
