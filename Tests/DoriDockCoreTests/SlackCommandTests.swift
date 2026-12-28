import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    private func command(_ args: [String]) async -> CLIResult {
        await DockCLI(paths: paths).execute(["slack"] + args + ["--dori", "a"], api: api)
    }

    func testWorkAndOwnerRefusalsDoNotPostOrSaveAnAnswer() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.allowWorkRequests = false
        let app = try await service()
        try await app.ingest(event())
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let args = ["reply", "--thread", "dock:" + id, "--text", "on it"]
        let disabled = await command(args + ["--todo", "Deploy"])
        XCTAssertEqual(disabled.exitCode, 64)
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .user, token: "xoxp-private")
        let forbidden = await command(args + ["--as-owner"])
        XCTAssertEqual(forbidden.exitCode, 64)
        try SlackCredentialStore(paths: paths, profileId: "a").remove(kind: .user)
        profile.slack?.sendAsOwner = true
        try settings.save(.init(profiles: [profile]))
        let missing = await command(args + ["--as-owner"])
        XCTAssertEqual(missing.exitCode, 64)
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
        XCTAssertTrue(try store.slackTodos(threadId: id).isEmpty)
        XCTAssertEqual(try store.messages(threadId: id).map(\.role), [.requester])
    }

    func testReadEnforcesMembershipAndDirectMessageScopeBeforeHistory() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.readScope = .invitedChannelsOnly
        _ = try await service()
        for channel in ["D1", "C9"] {
            let denied = await command(["read", "--channel", channel])
            XCTAssertEqual(denied.exitCode, 64)
        }
        let blocked = await transport.historyReads
        XCTAssertEqual(blocked, 0)
        let allowed = await command(["read", "--channel", "#dev"])
        XCTAssertEqual(allowed.stdout, """
            1970-01-01T00:00:11Z Sam "ordinary"
            1970-01-01T00:00:12Z Sam "<@U0> missed"
            """)
    }

    func testStatusBindsOnceAndRejectsAnotherTeamWithoutLeakingTokens() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        let credentials = SlackCredentialStore(paths: paths, profileId: "a")
        try credentials.save(kind: .bot, token: "xoxb-private")
        try credentials.save(kind: .app, token: "xapp-private")
        let ok = await command(["status"])
        XCTAssertEqual(ok.exitCode, 0)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.appId, "A1")
        profile.slack?.teamId = "T2"
        try settings.save(.init(profiles: [profile]))
        let mismatch = await command(["status"])
        XCTAssertNotEqual(mismatch.exitCode, 0)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.teamId, "T2")
        let argv = await command(["token", "--kind", "bot", "xoxb-private"])
        XCTAssertEqual(argv.exitCode, 64)
        for result in [ok, mismatch, argv] {
            XCTAssertFalse((result.stdout + result.stderr).contains("private"))
        }
    }

    func testUserScopeIsOptInAndInstructionsAreProfileScoped() throws {
        let cli = "/bin/dori-dock"
        let command = "'\(cli)' slack reply --dori 'a' --thread <threadId>"
        XCTAssertTrue(LeadInstructions.generate(profile: profile, cliPath: cli).contains(command))
        for enabled in [false, true] {
            var slack = try XCTUnwrap(profile.slack)
            slack.sendAsOwner = enabled
            struct Manifest: Decodable {
                struct OAuth: Decodable { let scopes: [String: [String]] }
                let oauth_config: OAuth
            }
            let manifest = try JSONDecoder().decode(Manifest.self, from: Data(slack.manifest().utf8))
            XCTAssertEqual(manifest.oauth_config.scopes["user"], enabled ? ["chat:write"] : nil)
        }
        profile.slack = nil
        XCTAssertFalse(LeadInstructions.generate(profile: profile, cliPath: cli).contains(command))
    }
}
