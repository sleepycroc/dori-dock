import XCTest
@testable import DoriDockCore

extension GitHubSourceTests {
    private func pollReviewers(_ logins: [String]?) async throws {
        let data = Data(pull().utf8)
        var item = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        item["requested_reviewers"] = logins?.map { ["login": $0] }
        await fixture.page(String(decoding: try JSONSerialization.data(withJSONObject: [item]), as: UTF8.self))
        try await source.pollOnce(now: now)
    }

    func testOmittedReviewersDoNotRepeatExistingRequest() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var review = rule(.prReviewRequested)
        review.createdAt = now
        let store = try prepare([review])
        try await pollReviewers(["other_user"])
        try await pollReviewers(nil)
        try await pollReviewers(["other_user"])

        XCTAssertEqual(try seen(store), [])
        XCTAssertTrue(try store.threads().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("qa").path))
    }

    func testFirstKnownReviewersBaselineThenNewReviewerDelivers() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var review = rule(.prReviewRequested)
        review.createdAt = now
        let store = try prepare([review])
        try await pollReviewers(nil)
        try await pollReviewers(["other_user"])
        XCTAssertTrue(try store.threads().isEmpty)
        try await pollReviewers(nil)
        try await pollReviewers(["other_user", "new_user"])

        XCTAssertEqual(try store.threads().map(\.title), ["o/a#7"])
        XCTAssertEqual(try lines().filter { $0.contains("github.pr.reviewRequested") }.count, 1)
    }

    func testMissingMergeTimeDoesNotRepeatMerge() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var merge = rule(.prMerged)
        merge.createdAt = now
        let store = try prepare([merge])
        let merged = pull(state: "closed", merged: true)
        var sparse = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(merged.utf8)) as? [String: Any])
        sparse.removeValue(forKey: "merged_at")
        for page in ["[\(merged)]", String(decoding: try JSONSerialization.data(withJSONObject: [sparse]), as: UTF8.self),
                     "[\(merged)]"] {
            await fixture.page(page)
            try await source.pollOnce(now: now)
        }
        XCTAssertTrue(try store.threads().isEmpty)
    }

    func testLegacyMixedCaseWatchKeepsFollowingItsThread() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule(.prOpened, .watch)])
        await fixture.page("[\(pull(sha: "ABC"))]")
        try await source.pollOnce(now: now)
        let id = try XCTUnwrap(store.threads().first?.id)
        for table in ["source_links", "source_seen", "source_cursor"] {
            try store.write("UPDATE \(table) SET key=replace(key,'o/a','O/A') WHERE source='github'", [])
        }
        await fixture.page("[\(pull(sha: "DEF"))]")
        try await source.pollOnce(now: now)
        XCTAssertEqual(try store.threads().map(\.id), [id])
        XCTAssertEqual(try store.messages(threadId: id).count, 2)
        XCTAssertEqual(try seen(store), ["o/a#7:github.pr.opened:ABC", "o/a#7:github.pr.updated:DEF"])
    }

    func testMixedCaseOriginsResolveTogetherWithoutWork() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var cautious = rule(.prOpened, .notifyOnly)
        cautious.conditions.origins = ["O/A"]
        let store = try prepare([rule(), cautious])
        try await source.pollOnce(now: now)
        await fixture.page("[\(pull())]")
        try await source.pollOnce(now: now)

        let requests = await fixture.requests
        XCTAssertEqual(requests, ["/repos/o/a/pulls", "/repos/o/a/pulls"])
        let threads = try store.threads()
        XCTAssertEqual(threads.map(\.title), ["o/a#7"])
        let thread = try XCTUnwrap(threads.first)
        XCTAssertEqual(thread.status, .waiting)
        XCTAssertEqual(try store.messages(threadId: thread.id).map(\.role), [.dori, .system])
        XCTAssertEqual(try seen(store), ["o/a#7:github.pr.opened:abc"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("qa").path))
    }

    private func lines() throws -> [Substring] {
        try String(contentsOf: paths.inboundFile("qa"), encoding: .utf8).split(separator: "\n")
    }

    func testTwoListenersDeliverOneLabeledConversation() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let work = rule()
        let store = try prepare([work])
        try await source.pollOnce(now: now)
        await fixture.page("[\(pull())]", etag: "v2")
        let first = source, second = source, stamp = now
        async let a: Void = first.pollOnce(now: stamp)
        async let b: Void = second.pollOnce(now: stamp)
        _ = try await (a, b)
        try await source.pollOnce(now: now)
        let threads = try store.threads()
        XCTAssertEqual(threads.count, 1)
        let thread = try XCTUnwrap(threads.first)
        XCTAssertEqual(thread.title, "o/a#7")
        XCTAssertEqual(thread.source, .github)
        XCTAssertEqual(thread.placement, .main)
        XCTAssertEqual(thread.labels, ["repo:o/a", "source:github"])
        let messages = try store.messages(threadId: thread.id)
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(messages.first?.source, .github)
        XCTAssertEqual(messages.first?.role, .dori)
        XCTAssertNil(messages.first?.requesterThread)
        XCTAssertEqual(messages.first?.text, "github.pr.opened o/a#7 by author: https://github.com/o/a/pull/7")
        XCTAssertEqual(try seen(store).count, 1)
        let inbound = try lines()
        XCTAssertEqual(inbound.count, 1)
        let line = try XCTUnwrap(inbound.first)
        XCTAssertTrue(line.hasSuffix(" source=github rule=\(work.id) origin=o/a#7 from=author"))
        let json = line.split(separator: " ", maxSplits: 6)[6].components(separatedBy: " source=")[0]
        let payload = try JSONDecoder().decode(String.self, from: Data(json.utf8))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        let facts = try XCTUnwrap(object["facts"] as? [String: Any])
        XCTAssertEqual(facts["headSha"] as? String, "abc")
        XCTAssertEqual(facts["author"] as? String, "author")
        XCTAssertEqual(facts["url"] as? String, "https://github.com/o/a/pull/7")
        XCTAssertEqual(facts["repo"] as? String, "o/a")
        XCTAssertEqual(facts["number"] as? Int, 7)
        XCTAssertEqual(facts["kind"] as? String, "github.pr.opened")
    }

    func testCautiousConflictAndVisiblePlacement() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule(), rule(.prOpened, .notifyOnly, .slackDori)])
        await fixture.page("[\(pull())]")
        try await source.pollOnce(now: now)
        let thread = try XCTUnwrap(store.threads().first)
        XCTAssertEqual(thread.placement, .main)
        let messages = try store.messages(threadId: thread.id)
        XCTAssertEqual(messages.map(\.role), [.dori, .system])
        XCTAssertTrue(messages.last?.text.contains("used notifyOnly/newConversation") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("qa").path))
    }

    func testTodoPromotesLinkedThreadWithoutDelivery() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let store = try prepare([rule(.prOpened, .notifyOnly, .slackDori), rule(.prUpdated, .todo, .original)])
        await fixture.page("[\(pull())]")
        try await source.pollOnce(now: now)
        let thread = try XCTUnwrap(store.threads().first)
        XCTAssertEqual(thread.placement, .slackDori)
        await fixture.page("[\(pull(sha: "def"))]")
        try await source.pollOnce(now: now)
        XCTAssertEqual(try store.threads().map(\.id), [thread.id])
        XCTAssertEqual(try store.thread(id: thread.id)?.placement, .main)
        let todos = try store.readRows("SELECT thread_id FROM block_todos WHERE status='open'", []) { $0.text(0) }
        XCTAssertEqual(todos, [thread.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("qa").path))
    }

    func testWatchContinuesOnlyForMatchingAuthorAndPR() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var watch = rule(.prOpened, .watch)
        watch.conditions.senders = ["author"]
        let store = try prepare([watch])
        let other = pull(8).replacingOccurrences(of: "author", with: "other")
        await fixture.page("[\(pull()),\(other)]")
        try await source.pollOnce(now: now)
        await fixture.page("[\(pull(sha: "next", review: true))]")
        try await source.pollOnce(now: now)
        let threads = try store.threads()
        XCTAssertEqual(threads.map(\.title), ["o/a#7"])
        let id = try XCTUnwrap(threads.first?.id)
        XCTAssertEqual(try store.messages(threadId: id).count, 3)
        XCTAssertEqual(try lines().filter { $0.hasPrefix("INBOUND dock qa \(id) ") }.count, 3)
    }
}
