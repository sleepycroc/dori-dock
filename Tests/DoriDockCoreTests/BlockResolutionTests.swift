import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testRequesterPolicyAfterOwnerCommand() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.capabilities.requests.defaultAction = .now
        profile.slack?.capabilities.requests.workTypes["lane"] = .decline
        profile.blocks = .init()
        profile.blocks?.rules = [.init(name: "Start", when: .appMention, action: .workNow)]
        let app = try await linkedService()
        try await app.ingest(question("<@U0> start", user: "U3"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try await app.ingest(question("<@U0> request", ts: "11.1"))
        let policy = await command(["policy", "--thread", id])
        XCTAssertEqual(policy.exitCode, 0, policy.stderr)
        XCTAssertTrue(policy.stdout.contains("Requester U1:"))
        XCTAssertTrue(policy.stdout.contains("lane: decline"))
        XCTAssertTrue(policy.stdout.contains("Rules: workNow/slackDori"))
    }

    func testOwnerCommandPolicyAfterRequester() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.blocks = .init()
        profile.blocks?.rules = [.init(name: "QuietCmd", when: .ownerCommand, action: .notifyOnly)]
        let app = try await linkedService()
        try await app.ingest(question("<@U0> request"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try await app.ingest(question("<@U0> stop", ts: "11.1", user: "U3"))
        let policy = await command(["policy", "--thread", id])
        XCTAssertEqual(policy.exitCode, 0, policy.stderr)
        XCTAssertTrue(policy.stdout.contains("Rules QuietCmd and Owner command disagree; used notifyOnly/slackDori."))
        XCTAssertFalse(policy.stdout.contains("Requester U1:"))
    }

    func testBlockConflictClampsBothGatesAndRecordsPolicy() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.capabilities.requests.defaultAction = .now
        profile.slack?.capabilities.requests.workTypes["lane"] = .decline
        profile.blocks = .init()
        profile.blocks?.rules = [
            .init(name: "Start", when: .appMention, action: .workNow, placement: .newConversation),
            .init(name: "Check", when: .appMention, conditions: .init(senders: ["U1"], origins: ["C1"], requester: .other),
                  action: .notifyOnly, placement: .original),
            .init(name: "Owner", when: .appMention, conditions: .init(requester: .owner), action: .reply),
        ]
        let app = try await service()
        try await app.ingest(event())
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let result = try XCTUnwrap(store.latestBlockRules(threadId: id))
        let note = "Rules Start and Check disagree; used notifyOnly/newConversation."
        XCTAssertEqual(result.conflict, note)
        XCTAssertEqual(result.ids.suffix(2), profile.blocks?.rules.prefix(2).map(\.id)[...])
        XCTAssertEqual(try store.messages(threadId: id).map(\.text), ["status?", note])
        let policy = await command(["policy", "--thread", id])
        XCTAssertTrue(policy.stdout.contains(note))
        XCTAssertTrue(policy.stdout.contains("Without work type: notifyOnly"))
        XCTAssertTrue(policy.stdout.contains("code: notifyOnly"))
        XCTAssertTrue(policy.stdout.contains("lane: decline"))
        let reply = await command(["reply", "--thread", id, "--text", "Ready"])
        let post = await command(["post", "--thread", id, "--channel", "C1", "--text", "Ready"])
        XCTAssertEqual([reply.exitCode, post.exitCode], [64, 64])
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
    }

    func testBlockParityWithLegacyRequests() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var index = 100
        for policy in SlackRequestPolicy.Action.allCases {
            profile.slack?.capabilities.requests.defaultAction = policy
            let app = try await linkedService()
            let slack = try XCTUnwrap(profile.slack)
            let store = app.threads.store
            for (via, channel, mention) in [(SlackVia.app, "D1", SlackMention?.none), (.app, "C1", nil),
                                            (.owner, "C1", .personal), (.both, "C1", .here), (.followUp, "C1", nil)] {
                index += 1
                let id = "case\(index)"
                let ts = "\(index).1"
                let link = SlackThread(threadId: id, teamId: "T1", channelId: channel, channelName: "dev",
                                       threadTs: ts, requesterId: "U1", requesterName: "Sam", permalink: "", createdAt: Date())
                let source = SourceEvent(source: .slack, kind: via == .owner ? .ownerMention : .appMention,
                                         senderId: "U1", senderName: "Sam", isOwner: false, isBot: false,
                                         container: channel, item: ts, requester: .other("U1"), text: "Ask")
                let result = DockBlocks().resolve(source, via: via, settings: slack)
                let request = SlackRequest(link: link, ts: ts, text: "Ask", via: via, mention: mention, rules: result)
                try store.recordSlackRequest(request) { message in
                    let line = try InboundLine(doriId: "a", message: message, slackUser: "U1", channel: channel).encoded()
                    let suffix = via == .followUp ? " via=follow-up" : ""
                    XCTAssertEqual(line, "INBOUND dock a \(id) \(link.createdAt.ISO8601Format()) slack \"Ask\" from=U1 channel=\(channel)\(suffix)")
                }
                var outputs: [String] = []
                for legacy in [false, true] {
                    if legacy { try store.write("UPDATE messages SET block_rules=NULL WHERE thread_id=?", [.text(id)]) }
                    let text = await command(["policy", "--thread", id])
                    XCTAssertEqual(text.exitCode, 0)
                    outputs.append(text.stdout)
                    let reply = await command(["reply", "--thread", id, "--text", "OK"])
                    let post = await command(["post", "--thread", id, "--channel", "C1", "--text", "OK"])
                    XCTAssertEqual(reply.exitCode, via == .owner || via == .followUp ? 64 : 0, reply.stderr)
                    XCTAssertEqual(post.exitCode, policy == .now ? 0 : 64, post.stderr)
                }
                XCTAssertEqual(outputs.first, outputs.last)
            }
        }
    }
}
