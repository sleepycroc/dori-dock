@testable import DoriDockCore
import XCTest

extension GitHubSourceTests {
    func testOptionalFieldsDoNotBlockNeighboringPulls() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule()])
        let ghost = pull(10).replacingOccurrences(of: #""draft":false,"#, with: "")
            .replacingOccurrences(of: #"{"login":"author","id":3}"#, with: "null")
        let sparse = pull(11).replacingOccurrences(of: #","draft":false"#, with: #","body":null"#)
            .replacingOccurrences(of: #""merged_at":null,"#, with: "")
            .replacingOccurrences(of: ",\n\"requested_reviewers\":[]", with: "")
        await fixture.page("[\(ghost),\(pull()),\(sparse)]")
        try await source.pollOnce(now: now)
        XCTAssertEqual(try store.threads().compactMap(\.title).sorted(), ["o/a#10", "o/a#11", "o/a#7"])
    }

    func testMalformedItemReportsErrorAfterDeliveringValidPull() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule()])
        let invalid = pull(10).replacingOccurrences(of: #""number":10"#, with: #""number":null"#)
        await fixture.page("[\(invalid),\(pull())]")
        let result = await DockCLI(paths: paths).execute(["github", "poll", "--dori", "qa", "--once"],
                                                        githubTransport: fixture)
        XCTAssertEqual(result.exitCode, 1)
        XCTAssertTrue(result.stderr.contains("1 malformed"))
        XCTAssertEqual(try store.threads().map(\.title), ["o/a#7"])
    }
}

struct GitHubFixture: GitHubTransport {
    static let token = "ghp_fixture"
    var status = 200
    var headers: [String: String] = [:]
    var body = #"{"login":"sleepycroc","id":42,"type":"User"}"#
    var inspect: @Sendable (URLRequest) throws -> Void = { _ in }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try inspect(request)
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
        return (Data(body.utf8), response)
    }
}

@MainActor
final class GitHubAPITests: XCTestCase {
    private let token = GitHubFixture.token
    private let base = "https://api.example.com/"

    func testUserRequestAndIdentity() async throws {
        let fixture = GitHubFixture { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/user")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(GitHubFixture.token)")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-GitHub-Api-Version"), "2022-11-28")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "dori-dock")
        }
        let api = GitHubAPI(token: token, transport: fixture, base: base)
        XCTAssertFalse(String(reflecting: api).contains(token))
        let user = try await api.user()
        XCTAssertEqual(user.login, "sleepycroc")
        XCTAssertEqual(user.id, 42)
    }

    func testPullPageAndConditionalRequest() async throws {
        let body = """
        [{"number":7,"title":"Example","html_url":"https://example.com/o/r/pull/7","state":"closed",
          "merged_at":"2026-10-03T00:00:00Z","draft":false,"user":{"login":"author","id":3},
          "head":{"sha":"abc123"},"updated_at":"2026-10-04T00:00:00Z","created_at":"2026-10-01T00:00:00Z",
          "requested_reviewers":[{"login":"reviewer","id":5}]}]
        """
        let fixture = GitHubFixture(headers: ["ETag": #"W/"new""#], body: body) { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString,
                           "http://localhost:8000/repos/o/r/pulls?state=all&sort=updated&direction=desc&per_page=50")
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), #""old""#)
        }
        let api = GitHubAPI(token: token, transport: fixture, base: "http://localhost:8000")
        guard case .items(let items, let etag) = try await api.pulls(owner: "o", repo: "r", etag: #""old""#)
        else { return XCTFail("Expected pull requests") }
        XCTAssertEqual(etag, #"W/"new""#)
        let pull = try XCTUnwrap(items.first)
        XCTAssertEqual(pull.number, 7)
        XCTAssertEqual(pull.title, "Example")
        XCTAssertEqual(pull.htmlUrl, "https://example.com/o/r/pull/7")
        XCTAssertEqual(pull.state, "closed")
        XCTAssertFalse(try XCTUnwrap(pull.draft))
        XCTAssertEqual(pull.user?.login, "author")
        XCTAssertEqual(pull.head.sha, "abc123")
        XCTAssertEqual(try XCTUnwrap(pull.requestedReviewers).map(\.login), ["reviewer"])
        XCTAssertEqual(pull.createdAt, "2026-10-01T00:00:00Z")
        XCTAssertEqual(pull.mergedAt, "2026-10-03T00:00:00Z")
        XCTAssertEqual(pull.updatedAt, "2026-10-04T00:00:00Z")
        let cached = GitHubAPI(token: token, transport: GitHubFixture(status: 304, body: ""), base: base)
        guard case .notModified = try await cached.pulls(owner: "o", repo: "r", etag: etag)
        else { return XCTFail("Expected no change") }
    }

    func testFailuresNeverEchoResponseOrTransportSecrets() async {
        let cases: [(Int, GitHubError)] = [
            (401, .unauthorized), (403, .forbidden(reset: 123)), (429, .rateLimited(reset: 123)),
            (404, .notFound), (503, .http(503)), (200, .decoding)
        ]
        for (status, expected) in cases {
            let fixture = GitHubFixture(status: status, headers: ["X-RateLimit-Reset": "123"], body: token)
            await assertFailure(fixture, expected)
        }
        await assertFailure(GitHubFixture(status: 403, headers: ["X-RateLimit-Remaining": "0"]), .rateLimited(reset: nil))
        await assertFailure(GitHubFixture { _ in throw NSError(domain: GitHubFixture.token, code: 1) }, .connection)
        for url in ["http://example.com", "http://localhost.example.com", "ftp://localhost", "https://a:b@example.com"] {
            await assertFailure(GitHubFixture { _ in XCTFail("Unsafe request") }, .connection, url)
        }
    }

    private func assertFailure(_ fixture: GitHubFixture, _ expected: GitHubError, _ url: String? = nil) async {
        do {
            _ = try await GitHubAPI(token: token, transport: fixture, base: url ?? base).user()
            XCTFail("Expected GitHub failure")
        } catch {
            XCTAssertEqual(error as? GitHubError, expected)
            XCTAssertFalse(error.localizedDescription.contains(token))
            XCTAssertFalse(String(reflecting: error).contains(token))
        }
    }
}
