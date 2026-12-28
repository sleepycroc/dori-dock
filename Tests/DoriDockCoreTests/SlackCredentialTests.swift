import DoriDockCore
import XCTest

final class SlackCredentialTests: XCTestCase {
    func testPrivateCredentialsAreIsolatedAndNeverFollowLinks() throws {
        let files = FileManager.default
        let paths = DockPaths(root: files.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? files.removeItem(at: paths.root) }
        let a = SlackCredentialStore(paths: paths, profileId: "a")
        let b = SlackCredentialStore(paths: paths, profileId: "b")
        try a.save(kind: .bot, token: "xoxb-example")
        XCTAssertNil(try b.load(kind: .bot))
        XCTAssertThrowsError(try b.save(kind: .bot, token: "xapp-invalid"))
        try b.save(kind: .app, token: "xapp-example")
        try b.remove(kind: .app)
        XCTAssertFalse(try b.hasToken(kind: .app))
        let dir = paths.profileDirectory("a").appendingPathComponent("slack")
        let file = dir.appendingPathComponent("credentials.json")
        XCTAssertEqual(try files.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try files.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        let link = paths.profileDirectory("b").appendingPathComponent("slack/credentials.json")
        try files.removeItem(at: link)
        try files.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try b.load(kind: .bot))
        XCTAssertThrowsError(try b.save(kind: .bot, token: "xoxb-other"))
        XCTAssertEqual(try a.load(kind: .bot), "xoxb-example")
    }
}
