import XCTest
@testable import DoriDockCore

actor PullFixture: GitHubTransport {
    var response = GitHubFixture(body: "[]")
    private(set) var requests: [String] = []
    private(set) var validators: [String?] = []

    func page(_ body: String = "[]", etag: String = "v1", status: Int = 200) {
        response = GitHubFixture(status: status, headers: ["ETag": etag], body: body)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(GitHubFixture.token)")
        requests.append(try XCTUnwrap(request.url?.path))
        validators.append(request.value(forHTTPHeaderField: "If-None-Match"))
        return try await response.send(request)
    }
}

@MainActor
final class GitHubSourceTests: XCTestCase {
    let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let fixture = PullFixture()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var settings: SettingsStore { .init(paths: paths, locations: .init()) }
    var source: GitHubSource { .init(profileId: "qa", paths: paths, transport: fixture) }

    func rule(_ kind: DockEventKind = .prOpened, _ action: DockRuleAction = .workNow,
              _ placement: DockPlacement = .newConversation) -> DockRule {
        DockRule(name: action.rawValue, when: kind, conditions: .init(origins: ["o/a"]),
                 action: action, placement: placement, does: "review it", createdAt: Date(timeIntervalSince1970: 1))
    }

    func prepare(_ rules: [DockRule]) throws -> ThreadStore {
        var blocks = DockBlocks()
        blocks.rules = rules
        let profiles = ["qa", "other"].map { id in
            DoriProfile(id: id, name: id, workingDirectory: paths.root.path,
                        configPath: paths.root.appendingPathComponent(id + ".json").path,
                        stateDirOverride: paths.root.appendingPathComponent(id + "-state").path,
                        github: .init(login: id), blocks: id == "qa" ? blocks : nil)
        }
        try settings.save(.init(profiles: profiles))
        try GitHubCredentialStore(paths: paths, profileId: "qa").replace(GitHubFixture.token) {}
        try GitHubCredentialStore(paths: paths, profileId: "other").replace("ghp_other") {}
        return try ThreadStore(profileId: "qa", paths: paths)
    }

    func pull(_ number: Int = 7, sha: String = "abc", state: String = "open", merged: Bool = false,
              review: Bool = false, created: String = "2026-01-01T00:00:00Z") -> String {
        """
        {"number":\(number),"title":"Review","html_url":"https://github.com/o/a/pull/\(number)","state":"\(state)",
        "merged_at":\(merged ? "\"2026-01-02T00:00:00Z\"" : "null"),"draft":false,"user":{"login":"author","id":3},
        "head":{"sha":"\(sha)"},"updated_at":"2026-01-02T00:00:00Z","created_at":"\(created)",
        "requested_reviewers":\(review ? #"[{"login":"reviewer","id":5}]"# : "[]")}
        """
    }

    func seen(_ store: ThreadStore) throws -> [String] {
        try store.readRows("SELECT key FROM source_seen WHERE source='github' ORDER BY key", []) { $0.text(0) ?? "" }
    }

    func testOldPullEnteringWindowBaselinesThenDeliversUpdate() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var opened = rule()
        opened.createdAt = Date(timeIntervalSince1970: 1_767_225_600)
        let store = try prepare([opened, rule(.prUpdated)])
        try await source.pollOnce(now: now)
        let old = "2025-06-01T00:00:00Z"
        await fixture.page("[\(pull(created: old))]")
        try await source.pollOnce(now: now)
        XCTAssertTrue(try store.threads().isEmpty)
        XCTAssertEqual(try seen(store), [])

        await fixture.page("[\(pull(sha: "def", created: old))]")
        try await source.pollOnce(now: now)
        XCTAssertEqual(try seen(store), ["o/a#7:github.pr.updated:def"])
        XCTAssertEqual(try store.threads().map(\.title), ["o/a#7"])
    }

    func testFirstPollAndConditionalTransitions() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var missing = rule()
        missing.createdAt = nil
        let store = try prepare([missing])
        let poll = source
        let ignore: GitHubSource.Handler = { _, _, _ in nil }
        await fixture.page("[\(pull()),\(pull(8))]")
        try await poll.pollOnce(now: now, handle: ignore)
        XCTAssertEqual(try seen(store), [])
        XCTAssertTrue(try store.threads().isEmpty)
        await fixture.page(status: 304)
        try await poll.pollOnce(now: now, handle: ignore)
        XCTAssertEqual(try seen(store), [])
        await fixture.page("[\(pull(sha: "def", review: true)),\(pull(8, state: "closed"))]", etag: "v2")
        try await poll.pollOnce(now: now, handle: ignore)
        await fixture.page("[\(pull(sha: "def", state: "closed", merged: true))]")
        try await poll.pollOnce(now: now, handle: ignore)
        let validators = await fixture.validators
        XCTAssertEqual(validators, [nil, "v1", "v1", "v2"])
        XCTAssertEqual(try seen(store), [
            "o/a#7:github.pr.merged:2026-01-02T00:00:00Z",
            "o/a#7:github.pr.reviewRequested:2026-01-02T00:00:00Z",
            "o/a#7:github.pr.updated:def",
            "o/a#8:github.pr.closed:2026-01-02T00:00:00Z"
        ])
    }

    func testScopedOriginsAndRemoval() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var disabled = rule()
        disabled.enabled = false
        disabled.conditions.origins = ["o/disabled"]
        var slack = rule(.appMention)
        slack.conditions.origins = ["o/slack"]
        let store = try prepare([rule(), rule(.prUpdated), disabled, slack])
        await fixture.page("[\(pull()),\(pull(8, created: "1970-01-01T00:00:00Z"))]")
        let poll = source
        let ignore: GitHubSource.Handler = { _, _, _ in nil }
        try await poll.pollOnce(now: now, handle: ignore)
        XCTAssertEqual(try seen(store), ["o/a#7:github.pr.opened:abc"])
        try await GitHubSource(profileId: "other", paths: paths, transport: fixture).pollOnce(now: now, handle: ignore)
        try settings.update(id: "qa") { saved in
            var next = saved
            next.blocks = nil
            return next
        }
        try await poll.pollOnce(now: now, handle: ignore)
        let requests = await fixture.requests
        XCTAssertEqual(requests, ["/repos/o/a/pulls"])
    }
}
