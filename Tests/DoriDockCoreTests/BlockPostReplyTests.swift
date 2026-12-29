import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    private func underPost(_ ts: String, _ text: String, type: String = "message", user: String = "U1") throws -> SlackEvent {
        try event("""
            {"type":"\(type)","channel":"C1","thread_ts":"11.000001","ts":"\(ts)","user":"\(user)","text":"\(text)"}
            """)
    }

    func testPostRepliesStayInOwnerConversationInEitherOrder() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.whoCanAsk = .members
        let app = try await linkedService()
        let store = app.threads.store
        let id = try app.threads.send(text: "Ask the team", source: .text)
        _ = try await app.publish(.init(thread: id, channel: "C1", text: "Ready?", asOwner: false))
        for user in ["U0", "U3", "U2", "UBOT"] {
            try await app.ingest(underPost("11.9", "<@U0> no", user: user))
        }
        try await app.ingest(underPost("12", "Yes"))
        try await app.ingest(underPost("12", "Yes"))
        for (ts, first) in [("13", true), ("14", false)] {
            let message = try underPost(ts, "<@U0> Ready")
            let tag = try underPost(ts, "<@U0> Ready", type: "app_mention")
            for item in first ? [tag, message] : [message, tag] { try await app.ingest(item) }
        }
        XCTAssertEqual(try store.threads().map(\.id), [id])
        XCTAssertTrue(try store.slackThreads().isEmpty)
        let replies = try store.messages(threadId: id).filter { $0.role == .requester }
        XCTAssertEqual(replies.map(\.text), ["Yes", "Ready", "Ready"])
        XCTAssertTrue(replies.allSatisfy { $0.requesterThread == id && $0.slackVia == .followUp })
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(log.count, 4)
        XCTAssertTrue(log.dropFirst().allSatisfy {
            $0.hasPrefix("INBOUND dock a \(id) ") && $0.hasSuffix(" from=U1 channel=C1 via=follow-up")
        })
        XCTAssertEqual(try store.slackCursor(channelId: "C1"), "14")
        let receipts = await transport.reactions
        XCTAssertEqual(receipts.compactMap { $0["timestamp"] }, ["12", "13", "14"])
    }

    func testDisabledPostRuleAndExistingRootUseNormalRouting() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try profile.setDefaultRule(.post, enabled: false)
        let app = try await linkedService()
        let id = try app.threads.send(text: "Ask", source: .text)
        _ = try await app.publish(.init(thread: id, channel: "C1", text: "Ready?", asOwner: false))
        try await app.ingest(underPost("12", "Ignored"))
        try await app.ingest(underPost("13", "<@U0> Hello"))
        try profile.setDefaultRule(.post, enabled: true)
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(underPost("14", "<@U0> Again"))
        let store = app.threads.store
        let linked = try XCTUnwrap(store.slackThreads().first)
        XCTAssertNotEqual(id, linked.threadId)
        XCTAssertEqual(try store.messages(threadId: linked.threadId).map(\.text), ["Hello", "Again"])
        XCTAssertEqual(try store.messages(threadId: id).count, 2)
    }
}
