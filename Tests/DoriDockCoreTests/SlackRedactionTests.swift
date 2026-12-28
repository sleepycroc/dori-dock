import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testEchoedTokenShapesStayOutOfSettingsAndStatus() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .bot, token: "xoxb-private")
        await transport.respond(to: "xoxb-private", with: """
            {"ok":true,"team_id":"T1","user_id":"U0","api_app_id":"A1",
             "team":"Home xoxb-private","user":"Agent xapp-unrelated"}
            """)
        let result = await command(["status"])
        let disk = try String(contentsOf: paths.settingsFile, encoding: .utf8)
        XCTAssertFalse(disk.contains("xoxb-"))
        XCTAssertFalse((result.stdout + result.stderr).contains("xapp-"))
        XCTAssertFalse((result.stdout + result.stderr).contains("xoxb-"))
    }

    func testRequesterTokenShapesNeverReachHistoryOrInbound() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        try await app.ingest(event("""
            {"type":"app_mention","channel":"C1","ts":"1","user":"U1","text":"<@U0> xoxs-sensitive"}
            """))
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let message = try XCTUnwrap(store.messages(threadId: id).first)
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8)
        XCTAssertFalse(message.text.contains("xoxs-"))
        XCTAssertFalse(log.contains("xoxs-"))
    }
}
