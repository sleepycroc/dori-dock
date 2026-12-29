import XCTest
@testable import DoriDockCore

private struct ClosureTransport: GitHubTransport {
    let list: PullFixture
    let detail: GitHubFixture?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if request.url?.path == "/repos/o/a/pulls" { return try await list.send(request) }
        XCTAssertEqual(request.url?.path, "/repos/o/a/pulls/7")
        XCTAssertNil(request.url?.query)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(GitHubFixture.token)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
        return try await XCTUnwrap(detail).send(request)
    }
}

extension GitHubSourceTests {
    private func sparse(_ state: String) throws -> String {
        let data = Data(pull(state: state).utf8)
        var item = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        item.removeValue(forKey: "merged_at")
        return String(decoding: try JSONSerialization.data(withJSONObject: item), as: UTF8.self)
    }

    private func poll(_ items: String, detail: GitHubFixture? = nil) async throws {
        await fixture.page("[\(items)]", etag: "page")
        let transport = ClosureTransport(list: fixture, detail: detail)
        try await GitHubSource(profileId: "qa", paths: paths, transport: transport).pollOnce(now: now)
    }

    private func closures() throws -> ThreadStore {
        var close = rule(.prClosed), merge = rule(.prMerged)
        close.createdAt = now
        merge.createdAt = now
        return try prepare([close, merge])
    }

    private func assertDelivery(_ store: ThreadStore, _ kind: String) throws {
        XCTAssertEqual(try seen(store), ["o/a#7:github.pr.\(kind):2026-01-02T00:00:00Z"])
        XCTAssertEqual(try store.threads().map(\.title), ["o/a#7"])
        let lines = try String(contentsOf: paths.inboundFile("qa"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines.first?.contains("github.pr.\(kind)") == true)
    }

    func testSparseCloseResolvesNullBeforeConfirmation() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try closures()
        let closed = pull(state: "closed")
        try await poll(pull())
        try await poll(sparse("closed"), detail: GitHubFixture(body: closed))
        XCTAssertEqual(try seen(store), ["o/a#7:github.pr.closed:2026-01-02T00:00:00Z"])
        try await poll(closed)
        try assertDelivery(store, "closed")
    }

    func testSparseOpenThenConfirmedMerge() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try closures()
        try await poll(sparse("open"))
        let merged = pull(state: "closed", merged: true)
        try await poll(merged)
        try await poll(merged)
        try assertDelivery(store, "merged")
    }

    func testSparseCloseResolvesTimestampWithoutClosing() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try closures()
        try await poll(pull())
        let page = try sparse("closed")
        try await poll(page, detail: GitHubFixture(body: pull(state: "closed", merged: true)))
        try await poll(page)
        try assertDelivery(store, "merged")
    }

    func testSparseCloseRetriesFailedDetailWithoutValidator() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try closures()
        try await poll(pull())
        let page = try sparse("closed")
        do {
            try await poll(page, detail: GitHubFixture(status: 503, body: #"{"message":"Unavailable"}"#))
            XCTFail("Expected a failed detail lookup")
        } catch let error as GitHubError {
            XCTAssertEqual(error, .http(503))
        }
        XCTAssertTrue(try seen(store).isEmpty)
        XCTAssertTrue(try store.threads().isEmpty)
        try await poll(page, detail: GitHubFixture(body: pull(state: "closed")))
        let validators = await fixture.validators
        XCTAssertEqual(validators, [nil, "page", nil])
        try await poll(pull(state: "closed"))
        try assertDelivery(store, "closed")
    }

    func testSparseClosedBaselineThenConfirmedMerge() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try closures()
        try await poll(sparse("closed"))
        let merged = pull(state: "closed", merged: true)
        try await poll(merged)
        try await poll(merged)
        try assertDelivery(store, "merged")
    }

    func testCompleteCloseAndMergeEachDeliverOnceWithoutDetail() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try closures()
        try await poll("\(pull()),\(pull(8))")
        let page = "\(pull(state: "closed")),\(pull(8, state: "closed", merged: true))"
        try await poll(page)
        try await poll(page)
        XCTAssertEqual(try seen(store), [
            "o/a#7:github.pr.closed:2026-01-02T00:00:00Z",
            "o/a#8:github.pr.merged:2026-01-02T00:00:00Z"
        ])
        XCTAssertEqual(try store.threads().compactMap(\.title).sorted(), ["o/a#7", "o/a#8"])
    }
}
