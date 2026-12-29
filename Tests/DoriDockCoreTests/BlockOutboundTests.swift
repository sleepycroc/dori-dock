import XCTest
@testable import DoriDockCore

private struct HistoryFixture: SlackTransport {
    let base: SlackFixture
    let duringLookup: @Sendable () async throws -> Void

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if request.url?.lastPathComponent == "conversations.replies" { try await duringLookup() }
        return try await base.send(request)
    }
}

extension SlackServiceTests {
    func testDockApprovalDuringHistoryLookupPreservesUnruledHandoff() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(question("<@U3> deploy"))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let fixture = HistoryFixture(base: transport) {
            _ = try app.threads.send(text: "approve", source: .text, threadId: id)
        }
        let args = ["slack", "reply", "--dori", "a", "--thread", id, "--text", "Ack", "--todo", "Review"]
        let result = await DockCLI(paths: paths).execute(args, api: SlackAPI(transport: fixture))
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        XCTAssertEqual(try store.messages(threadId: id).map(\.role), [.requester, .owner, .dori])
        let posts = await transport.posts
        XCTAssertEqual(posts, [["channel": "C1", "thread_ts": "10.1", "text": "Ack"]])
        let todos = try store.slackTodos(threadId: id)
        XCTAssertEqual(todos.map(\.text), ["Review"])
        XCTAssertEqual(todos.map(\.status), [.open])
        XCTAssertEqual(try store.thread(id: id)?.placement, .main)
    }

    func testHeldCommandDuringHistoryLookupStopsHandoff() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.blocks = .init()
        profile.blocks?.rules = [.init(name: "Hold", when: .ownerCommand, action: .notifyOnly)]
        let app = try await linkedService()
        try await app.ingest(question("<@U3> deploy"))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let hold = try question("<@U0> stop", ts: "11.1", user: "U3")
        let fixture = HistoryFixture(base: transport) { try await app.ingest(hold) }
        let args = ["slack", "reply", "--dori", "a", "--thread", id, "--text", "Ack", "--todo", "Review"]
        let result = await DockCLI(paths: paths).execute(args, api: SlackAPI(transport: fixture))
        XCTAssertEqual(result.exitCode, 64)
        XCTAssertEqual(try store.messages(threadId: id).filter { $0.role == .owner }.map(\.slackVia), [.ownerCommand])
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
        XCTAssertTrue(try store.slackTodos(threadId: id).isEmpty)
        XCTAssertEqual(try store.thread(id: id)?.placement, .slackDori)
    }

    func testHeldCommandDoesNotAuthorizeReplyToOlderRequester() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.blocks = .init()
        profile.blocks?.rules = [.init(name: "Hold", when: .ownerCommand, action: .notifyOnly)]
        let app = try await linkedService()
        try await app.ingest(question("<@U0> request"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try await app.ingest(question("<@U0> stop", ts: "11.1", user: "U3"))
        let reply = await command(["reply", "--thread", id, "--text", "Ack"])
        XCTAssertEqual(reply.exitCode, 64)
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
    }

    func testNotifyConflictRefusesHandoffWithoutPullOut() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.capabilities.requests.defaultAction = .now
        profile.blocks = .init()
        profile.blocks?.rules = [.init(name: "Task", when: .ownerMention, action: .todo)]
        let app = try await linkedService()
        try await app.ingest(question("<@U3> issue"))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let policy = await command(["policy", "--thread", id])
        XCTAssertTrue(policy.stdout.contains("Rules Task and Owner mention disagree; used notifyOnly/slackDori."))
        let args = ["reply", "--thread", id, "--text", "Ack"]
        let plain = await command(args)
        let handoff = await command(args + ["--todo", "Review"])
        XCTAssertEqual([plain.exitCode, handoff.exitCode], [64, 64])
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
        XCTAssertTrue(try store.slackTodos(threadId: id).isEmpty)
        XCTAssertEqual(try store.thread(id: id)?.placement, .slackDori)
    }

    func testResolvedTodoAllowsOnlyHandoff() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.capabilities.requests.workTypes["message"] = .now
        profile.blocks = .init()
        profile.blocks?.rules = [.init(name: "Start", when: .appMention, action: .workNow)]
        let app = try await service()
        try await app.ingest(event())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let args = ["reply", "--thread", id, "--text", "Ack"]
        let plain = await command(args)
        let post = await command(["post", "--thread", id, "--channel", "C1", "--text", "Publish"])
        let handoff = await command(args + ["--todo", "Review"])
        XCTAssertEqual([plain.exitCode, post.exitCode, handoff.exitCode], [64, 64, 0])
        let posts = await transport.posts
        XCTAssertEqual(posts.map { $0["text"] }, ["Ack"])
    }
}
