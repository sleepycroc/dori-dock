import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testBlockPlacementAndPullOut() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        let store = app.threads.store
        try await app.ingest(event())
        let thread = try XCTUnwrap(store.threads().first)
        XCTAssertEqual(thread.source, .slack)
        XCTAssertEqual(thread.labels, ["channel:dev", "source:slack"])
        XCTAssertEqual(thread.placement, .slackDori)
        try await app.reply(.init(thread: thread.id, text: "OK", todo: nil, asOwner: false))
        XCTAssertEqual(try store.thread(id: thread.id)?.placement, .slackDori)
        try await app.reply(.init(thread: thread.id, text: "Ask", todo: "Review", asOwner: false))
        XCTAssertEqual(try store.thread(id: thread.id)?.placement, .main)
        XCTAssertEqual(try store.readRows("SELECT pulled_out_at IS NOT NULL FROM threads", []) { $0.text(0) }, ["1"])
        try await app.ingest(event(#"{"type":"app_mention","channel":"C1","ts":"3","thread_ts":"2.1","user":"U1","text":"Again"}"#))
        XCTAssertEqual(try store.thread(id: thread.id)?.placement, .main)
    }

    func testListenerPicksUpPlacementAndTogglesWithoutRestart() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        try profile.setDefaultRule(.app, enabled: false)
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(event())
        XCTAssertTrue(try app.threads.store.threads().isEmpty)
        try profile.setDefaultRule(.app, enabled: true, placement: .newConversation)
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(event())
        XCTAssertEqual(try app.threads.store.threads().map(\.placement), [.main])
        try profile.setDefaultRule(.app, placement: .slackDori)
        try profile.setDefaultRule(.work, enabled: false)
        try settings.save(.init(profiles: [profile]))
        try await app.ingest(question("<@U0> help"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        try await app.reply(.init(thread: id, text: "OK", todo: "Review", asOwner: false))
        XCTAssertEqual(try app.threads.store.thread(id: id)?.placement, .slackDori)
    }
}
