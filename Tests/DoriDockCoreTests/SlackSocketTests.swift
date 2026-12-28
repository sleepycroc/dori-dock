import XCTest
@testable import DoriDockCore

final class SlackSocketTests: XCTestCase {
    func testOnlyEnvelopesForBoundWorkspaceAndAppReachIngestion() throws {
        var settings = SlackSettings(appName: "App", ownerName: "Owner")
        settings.appId = "A1"
        let identity = SlackAccount.Identity(team: "T1", bot: "U0", verified: settings, botName: "App")
        func event(_ team: String, _ app: String) throws -> SlackEvent? {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let raw = """
            {"type":"events_api","envelope_id":"id","payload":{"team_id":"\(team)","api_app_id":"\(app)",
            "event":{"type":"app_mention","channel":"C1","user":"U1","ts":"1.2","text":"hello"}}}
            """
            return try decoder.decode(SocketEnvelope.self, from: Data(raw.utf8)).event(for: identity)
        }
        XCTAssertEqual(try event("T1", "A1")?.user, "U1")
        XCTAssertNil(try event("T2", "A1"))
        XCTAssertNil(try event("T1", "A2"))
    }
}
