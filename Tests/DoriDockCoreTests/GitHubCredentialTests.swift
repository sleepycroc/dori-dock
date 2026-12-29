@testable import DoriDockCore
import XCTest

final class GitHubCredentialTests: XCTestCase {
    func testPrivateFileIsIsolatedAndRollsBackFailedSettingsChanges() throws {
        let files = FileManager.default
        let paths = DockPaths(root: files.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? files.removeItem(at: paths.root) }
        let store = GitHubCredentialStore(paths: paths, profileId: "a")
        let dir = paths.profileDirectory("a").appendingPathComponent("github")
        let file = dir.appendingPathComponent("credentials.json")
        let token = "ghp_example"
        try store.replace(token) {}
        XCTAssertEqual(try files.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int, 0o700)
        XCTAssertEqual(try files.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        let data = try Data(contentsOf: file)
        let values = try JSONDecoder().decode([String: String].self, from: data)
        XCTAssertTrue(values == ["token": token])
        XCTAssertTrue(try GitHubCredentialStore(paths: paths, profileId: "b").load() == nil)
        XCTAssertTrue(try SlackCredentialStore(paths: paths, profileId: "a").load(kind: .bot) == nil)
        XCTAssertThrowsError(try store.replace("ghp_other") { throw CancellationError() })
        XCTAssertTrue(try store.load() == token)
        try store.replace(nil) {}
        XCTAssertFalse(files.fileExists(atPath: file.path))
        try files.createSymbolicLink(at: file, withDestinationURL: dir)
        XCTAssertThrowsError(try store.replace(token) {})
    }

    func testGitHubTokenScreenDropsEntireField() {
        for prefix in ["ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_"] {
            XCTAssertTrue(SlackContent.redacted("before \(prefix)example after") == "[redacted]")
        }
        XCTAssertEqual(SlackContent.redacted("github.com"), "github.com")
    }
}
