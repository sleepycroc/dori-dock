import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testBlockInstructionsRouteToProfileAndPostReplyPolicy() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let lead = LeadInstructions.generate(profile: profile, cliPath: "dock tool")
        for kind in ["rule", "view", "status"] {
            XCTAssertTrue(lead.contains("'dock tool' \(kind) draft --dori 'a' --thread <threadId>"))
        }
        XCTAssertTrue(lead.contains("'dock tool' <kind> confirm --dori 'a' --thread <threadId> --draft <draftId>"))
        let id = try app.threads.send(text: "Ask", source: .text)
        _ = try await app.publish(.init(thread: id, channel: "C1", text: "Ready?", asOwner: false))
        try await app.ingest(event(#"{"type":"message","channel":"C1","thread_ts":"11.000001","ts":"12","user":"U1","text":"Yes"}"#))
        let policy = await command(["policy", "--thread", id])
        XCTAssertEqual(policy.exitCode, 0)
        XCTAssertTrue(policy.stdout.contains("Post reply: information only"))
    }
}
