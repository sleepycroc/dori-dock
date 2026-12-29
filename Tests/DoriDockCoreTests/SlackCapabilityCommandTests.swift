import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    private func check(_ args: [String], _ code: Int32 = 0) async {
        let result = await command(args)
        XCTAssertEqual(result.exitCode, code, result.stderr)
    }

    func testLatestRequesterAndWorkTypeControlTodoAndMessageAuthority() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        let owner = try app.threads.send(text: "Configure", source: .text)
        try await app.ingest(question("<@U0> go"))
        let id = try XCTUnwrap(app.threads.store.slackThreads().first?.threadId)
        let reply = ["reply", "--thread", id, "--text", "Passed", "--todo", "Check"]
        let post = ["post", "--thread", id, "--channel", "C1", "--text", "hi"]
        let set = ["settings", "--thread", owner, "--set"]
        await check(post, 64)
        await check(["settings", "--thread", id, "--set", "requests-default=now"], 64)
        await check(set + ["request-person:U1=decline,request-type:merge-deploy=decline"])
        await check(reply, 64)
        try await app.ingest(question("<@U0> new", ts: "12.1", user: "U2"))
        await check(reply)
        await check(reply + ["--work-type", "merge-deploy"], 64)
        await check(set + ["request-person:U2=now,request-channel:#dev=todo"])
        let policy = await command(["policy", "--thread", id])
        XCTAssertTrue(policy.stdout.contains("message: todo (conflict: U2=now, C1=todo)"))
        await check(post, 64)
        await check(set + ["request-channel:C1=default"])
        await check(post)
        await check(post + ["--as-owner"], 64)
        XCTAssertEqual(try app.threads.store.slackTodos(threadId: id).count, 1)
    }

    func testSlackSettingsRequireNewOwnerApprovalAndRejectStaleValues() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let id = try XCTUnwrap(app.threads.store.slackThreads().first?.threadId)
        let dock = try app.threads.send(text: "Configure", source: .text)
        let set = ["settings", "--thread", dock, "--set"]
        let slack = ["settings", "--thread", id]
        let proposal = slack + ["--set", "owner-untagged=on"]
        let staged = await command(proposal)
        XCTAssertEqual(staged.exitCode, 64)
        let draft = try JSONDecoder().decode(PendingSettings.self, from: Data(staged.stdout.utf8))
        let confirm = slack + ["confirm", "--draft", draft.id]
        await check(confirm, 64)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.capabilities.ownerCommands.untaggedChannel, false)
        await check(set + ["receipt=off"])
        try await approveDM(app, ts: "4.1")
        let delayed = await command(confirm)
        XCTAssertEqual(delayed.exitCode, 64, "Pre-draft Slack message confirmed settings")
        guard delayed.exitCode == 64 else { return }
        try await approveDM(app, ts: String(draft.createdAt.timeIntervalSince1970 + 1))
        await check(confirm)
        let saved = try XCTUnwrap(settings.load().profiles.first?.slack)
        XCTAssertTrue(saved.capabilities.ownerCommands.untaggedChannel)
        XCTAssertFalse(saved.capabilities.receipt)
        await check(confirm, 64)
        let stale = await command(slack + ["--set", "requests-default=now"])
        let pending = try JSONDecoder().decode(PendingSettings.self, from: Data(stale.stdout.utf8))
        await check(set + ["requests-default=decline"])
        try await approveDM(app, ts: String(pending.createdAt.timeIntervalSince1970 + 2))
        await check(slack + ["confirm", "--draft", pending.id], 64)
        await check(set + ["settings-from-slack=off,owner-untagged=off"])
        let refused = await command(proposal)
        XCTAssertEqual(refused.exitCode, 64)
        XCTAssertTrue(refused.stdout.isEmpty)
        await check(set + ["owner-untagged=on"])
        XCTAssertEqual(try settings.load().profiles.first?.slack?.capabilities.ownerCommands.untaggedChannel, true)
        for invalid in ["unknown=on", "receipt=yes", "request-type:unknown=todo", "request-person:x=now"] {
            await check(set + [invalid], 64)
        }
    }

    private func approveDM(_ app: SlackService, ts: String) async throws {
        try await app.ingest(event("""
        {"type":"message","channel":"D1","channel_type":"im","user":"U3","ts":"\(ts)","thread_ts":"3.000010","text":"yes"}
        """))
    }

    func testSlackModeAndReceiveFlagsBothWaitForOwner() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let id = try XCTUnwrap(app.threads.store.slackThreads().first?.threadId)
        for (i, args) in [["mode", "draft", "--from-template", "notify-only"], ["mention", "--enabled", "off"]].enumerated() {
            let response = await command(args + ["--thread", id])
            XCTAssertEqual(response.exitCode, i == 0 ? 0 : 64)
            let draft = try JSONDecoder().decode(PendingMode.self, from: Data(response.stdout.utf8))
            let confirm = ["mode", "confirm", "--thread", id, "--draft", draft.id]
            await check(confirm, 64)
            XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMention.enabled, true)
            try await approveDM(app, ts: "6.\(i)")
            let delayed = await command(confirm)
            XCTAssertEqual(delayed.exitCode, 64, "Pre-draft Slack message confirmed mode or mention")
            guard delayed.exitCode == 64 else { return }
            try await approveDM(app, ts: String(draft.createdAt.timeIntervalSince1970 + Double(i + 1)))
            await check(confirm)
        }
        XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMention.enabled, false)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.modes.count, 2)
    }

    func testPostingListingEditingAndOwnerPostExclusion() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.sendAsOwner = true
        let app = try await service()
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .user, token: "xoxp-private")
        let id = try app.threads.send(text: "Post", source: .text)
        let post = ["post", "--thread", id, "--text", "hi", "--channel"]
        let edit = ["edit", "--thread", id, "--text", "edited"]
        let set = ["settings", "--thread", id, "--set"]
        await check(post + ["C1"])
        let list = await command(["posts", "--thread", id])
        let key = try XCTUnwrap(list.stdout.split(separator: " ").first)
        await check(edit + ["--post", String(key)])
        await check(edit + ["--post", "unknown"], 64)
        await check(post + ["U1"])
        await check(post + ["C1", "--as-owner"])
        await check(edit + ["--channel", "C1", "--ts", "13.000001"], 64)
        await check(set + ["edit-own=off,post-first=off"])
        await check(edit + ["--post", String(key)], 64)
        await check(post + ["C1"], 64)
        let posts = await transport.posts
        XCTAssertEqual(posts, ["C1", "D7", "C1"].map { ["channel": $0, "text": "hi"] })
        let updates = await transport.updates
        XCTAssertEqual(updates, [["channel": "C1", "ts": "11.000001", "text": "edited"]])
        XCTAssertEqual(try app.threads.store.appPosts(limit: 10).map(\.text), ["hi", "edited"])
        XCTAssertEqual(try app.threads.store.messages(threadId: id)[1].evidence, ["https://example.slack.com/archives/C1/p1"])
    }

    func testOnlyPublicScopeJoinsBeforeReading() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        let id = try app.threads.send(text: "Read", source: .text)
        await check(["read", "--channel", "C9"], 64)
        await check(["settings", "--thread", id, "--set", "read=public"])
        await check(["read", "--channel", "#news"])
        let joins = await transport.joins
        XCTAssertEqual(joins, ["C9"])
        let count = await transport.historyReads
        XCTAssertEqual(count, 1)
    }
}
