import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testOwnerTokenMustProveBothWorkspaceAndAppBeforePosting() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.sendAsOwner = true
        let app = try await service()
        try await app.ingest(event())
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        let credentials = SlackCredentialStore(paths: paths, profileId: "a")
        let reply = ["reply", "--thread", id, "--text", "Answer", "--as-owner"]
        try credentials.save(kind: .user, token: "xoxp-other")
        for fields in [
            #""team_id":"T1","api_app_id":"A999""#,
            #""team_id":"T1""#,
            #""team_id":"T2","api_app_id":"A1""#,
        ] {
            await transport.respond(to: "xoxp-other", with: #"{"ok":true,"user_id":"UOWNER",\#(fields)}"#)
            let status = await command(["status"])
            let refused = await command(reply)
            XCTAssertEqual(status.exitCode, 1)
            XCTAssertEqual(refused.exitCode, 1)
        }
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
        XCTAssertEqual(try store.messages(threadId: id).map(\.role), [.requester])

        try credentials.save(kind: .user, token: "xoxp-private")
        let accepted = await command(reply)
        XCTAssertEqual(accepted.exitCode, 0)
        XCTAssertEqual(try store.messages(threadId: id).map(\.role), [.requester, .dori])
    }
}
