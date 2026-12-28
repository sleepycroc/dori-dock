import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testUnverifiedAppTokenCannotBindProfile() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        let credentials = SlackCredentialStore(paths: paths, profileId: "a")
        try credentials.save(kind: .bot, token: "xoxb-private")
        try credentials.save(kind: .app, token: "xapp-other")
        for body in [
            #"{"ok":false,"error":"not_allowed_token_type"}"#,
            #"{"ok":true,"team_id":"T1"}"#,
            #"{"ok":true,"api_app_id":"A999"}"#,
        ] {
            await transport.respond(to: "xapp-other", with: body)
            let result = await command(["status"])
            XCTAssertEqual(result.exitCode, 1)
            XCTAssertTrue(result.stdout.isEmpty)
            XCTAssertNil(try settings.load().profiles.first?.slack?.appId)
        }
    }
}
