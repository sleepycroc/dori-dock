import XCTest
@testable import DoriDockCore

private actor LostResponse: SlackTransport {
    let upstream: SlackFixture
    private var failures = [502, 503, 0]

    init(_ upstream: SlackFixture) { self.upstream = upstream }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let accepted = try await upstream.send(request)
        guard let url = request.url, url.lastPathComponent == "chat.postMessage", !failures.isEmpty else { return accepted }
        let status = failures.removeFirst()
        if status == 0 { throw URLError(.timedOut) }
        let body = status == 502 ? "Bad Gateway" : #"{"ok":false,"error":"service_unavailable"}"#
        return (Data(body.utf8), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)))
    }
}

extension SlackServiceTests {
    func testPartialSuccessErrorsDoNotReleaseMirror() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let id = try XCTUnwrap(app.threads.store.slackThreads().first?.threadId)
        for code in ["internal_error", "fatal_error", "request_timeout"] {
            try app.threads.reply(threadId: id, text: code)
            await transport.fail("chat.postMessage", code: code)
            try await app.mirrorReplies()
            try await app.mirrorReplies()
        }
        let posts = await transport.posts
        XCTAssertEqual(posts.count, 3)
        XCTAssertEqual(try app.threads.store.messages(threadId: id).filter { $0.role == .system }.count, 3)
    }

    func testLostMirrorResponseKeepsReservationAndWarnsOncePerMessage() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        try await app.ingest(ownerDM())
        let store = app.threads.store
        let id = try XCTUnwrap(store.slackThreads().first?.threadId)
        let wire = SlackAPI(transport: LostResponse(transport))
        for text in ["gateway", "unavailable", "timeout"] {
            try app.threads.done(threadId: id, text: text)
            try await SlackService(account: app.account, api: wire).mirrorReplies()
            try await app.mirrorReplies()
        }
        let posts = await transport.posts
        XCTAssertEqual(posts.compactMap { $0["text"] }, ["gateway", "unavailable", "timeout"])
        XCTAssertEqual(try store.messages(threadId: id).filter { $0.role == .system }.count, 3)
        XCTAssertTrue(try store.appPosts(limit: 10).isEmpty)
        XCTAssertTrue(try store.mirrors(team: "T1").isEmpty)
    }
}
