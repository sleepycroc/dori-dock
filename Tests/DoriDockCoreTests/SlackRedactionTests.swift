import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testLegacyTokenInOwnerRulesDoesNotBlockEitherProfilesPolicyOrSurviveSave() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let sentinel = "xoxb-legacy-sentinel"
        profile.slack?.ownerMention.enabled = true
        profile.slack?.ownerMention.ownerUserId = "U3"
        var other = profile
        other.id = "b"
        other.configPath = "~/other.json"
        other.slack?.ownerMode.does = "Keep this rule."
        let legacy = DockSettings(profiles: [profile, other])
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as? [String: Any])
        var profiles = try XCTUnwrap(json["profiles"] as? [[String: Any]])
        var slack = try XCTUnwrap(profiles[0]["slack"] as? [String: Any])
        slack.removeValue(forKey: "modes")
        slack["ownerMention"] = ["enabled": true, "ownerUserId": "U3", "rules": "Private: \(sentinel)"]
        profiles[0]["slack"] = slack
        json["profiles"] = profiles
        try JSONSerialization.data(withJSONObject: json).write(to: paths.settingsFile)

        let cli = DockCLI(paths: paths)
        for id in ["b", "a"] {
            let result = await cli.execute(["slack", "policy", "--dori", id], api: api)
            XCTAssertEqual(result.exitCode, 0, result.stderr)
            XCTAssertFalse((result.stdout + result.stderr).contains(sentinel))
            XCTAssertEqual(result.stdout.contains("Keep this rule."), id == "b")
        }
        let loaded = try settings.load()
        XCTAssertEqual(loaded.profiles.map { $0.slack?.ownerMode.does }, ["", "Keep this rule."])
        try settings.save(loaded)
        let disk = try String(contentsOf: paths.settingsFile, encoding: .utf8)
        XCTAssertFalse(disk.contains(sentinel))
    }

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
