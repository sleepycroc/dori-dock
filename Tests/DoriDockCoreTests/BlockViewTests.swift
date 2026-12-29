import XCTest
@testable import DoriDockCore

final class BlockViewTests: XCTestCase {
    func testViewsOverlayGroupsAndDeletedStatuses() {
        let now = Date()
        var blocks = DockBlocks()
        let rows = [
            DockThread(id: "a", createdAt: now, updatedAt: now, source: .github, customStatus: "review", labels: ["repo:x"]),
            DockThread(id: "b", status: .done, createdAt: now, updatedAt: now, labels: ["repo:y"]),
            DockThread(id: "c", status: .waiting, createdAt: now, updatedAt: now),
            DockThread(id: "d", createdAt: now, updatedAt: now, placement: .slackDori, source: .slack),
        ]
        func ids(_ view: DockView) -> [String] { blocks.threads(in: view, threads: rows, now: now).flatMap { $0.threads.map(\.id) } }
        XCTAssertEqual(blocks.effectiveViews.map(ids), [["a","b","c"], ["d"], ["a"], ["c"], ["b"]])
        blocks.statuses = [.init(id: "review", name: "Review")]
        XCTAssertEqual(ids(blocks.effectiveViews[2]), [])
        var view = DockView(name: "Repos", filter: .init(statuses: ["custom:review"], sources: [.github], labels: ["repo:"], lastDays: 1))
        XCTAssertEqual(ids(view), ["a"])
        XCTAssertTrue(blocks.threads(in: view, threads: rows, now: now.addingTimeInterval(86_401))[0].threads.isEmpty)
        view.filter = .init(labels: ["repo:x"])
        XCTAssertEqual(ids(view), ["a"])
        view.filter = .init()
        view.groupByLabelPrefix = "repo:"
        XCTAssertEqual(blocks.threads(in: view, threads: rows).map(\.group), ["x","y","Other"])
        blocks.statuses = []
        XCTAssertEqual(ids(blocks.effectiveViews[2]), ["a"])
        blocks.views = []
        XCTAssertTrue(blocks.effectiveViews.isEmpty)
    }
}

extension SlackServiceTests {
    func testSlackLinkedBoundaryAndReplyRefresh() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let store = app.threads.store
        let id = try app.threads.send(text: "Ask", source: .text)
        _ = try await app.publish(.init(thread: id, channel: "C1", text: "Hi", asOwner: false))
        try await app.ingest(event())
        let linked = try XCTUnwrap(store.slackThreads().first?.threadId)
        let date = try XCTUnwrap(store.appPosts(thread: id, limit: 1).first?.date)
        let expiry = date.addingTimeInterval(259_200)
        XCTAssertEqual(try store.slackLinked(threadIds: [id], now: expiry), [id])
        XCTAssertEqual(try store.slackLinked(threadIds: [id, linked], now: expiry.addingTimeInterval(1)), [linked])
        try store.write("UPDATE slack_posts SET created_at=? WHERE thread_id=?", [.date(.distantPast), .text(id)])
        try await app.ingest(event(#"{"type":"message","channel":"C1","thread_ts":"11.000001","ts":"13","user":"U1","text":"ok"}"#))
        XCTAssertEqual(try store.slackLinked(threadIds: [id]), [id])
    }
}
