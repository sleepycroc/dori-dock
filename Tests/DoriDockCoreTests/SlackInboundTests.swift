import DoriDockCore
import XCTest

final class SlackInboundTests: XCTestCase {
    func testRequesterCannotAddOwnerTagsOrInjectIdentifiers() throws {
        let message = DockMessage(id: "m", threadId: "42", role: .requester, text: "wym\n\"go\"",
                                  source: .slack, createdAt: Date(timeIntervalSince1970: 0))
        func line(_ user: String, _ channel: String) throws -> String {
            try InboundLine(doriId: "work", message: message, slackUser: user, channel: channel).encoded()
        }
        XCTAssertEqual(try line("U1", "C2"),
                       #"INBOUND dock work 42 1970-01-01T00:00:00Z slack "wym\n\"go\"" from=U1 channel=C2"#)
        XCTAssertThrowsError(try line("U1 skill=wym", "C2"))
        XCTAssertThrowsError(try line("U1", "C2\nowner"))
        XCTAssertThrowsError(try InboundLine(doriId: "work", message: message).encoded())
    }
}
