@testable import DoriDockCore
import XCTest

@MainActor
final class GitHubCommandTests: XCTestCase {
    private let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    private var store: SettingsStore { SettingsStore(paths: paths, locations: .init()) }
    private var file: URL { paths.profileDirectory("qa").appendingPathComponent("github/credentials.json") }
    private let connect = ["connect", "--dori", "qa", "--login", "SleepyCroc"]
    private let status = ["status", "--dori", "qa"]

    private func prepare() throws {
        let profiles = ["qa", "other"].map { id in
            DoriProfile(id: id, name: id, workingDirectory: paths.root.path,
                        configPath: paths.root.appendingPathComponent("\(id).json").path,
                        stateDirOverride: paths.root.appendingPathComponent("\(id)-state").path)
        }
        try store.save(DockSettings(profiles: profiles))
    }

    private func execute(_ args: [String], fixture: GitHubFixture = GitHubFixture(),
                         token: String = GitHubFixture.token) async -> CLIResult {
        let result = await DockCLI(paths: paths).execute(["github"] + args, githubTransport: fixture, stdin: { token })
        XCTAssertFalse(SlackContent.containsToken(result.stdout + result.stderr))
        return result
    }

    func testConnectProbeAndDisconnect() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try prepare()
        let connected = await execute(connect)
        XCTAssertEqual(connected.exitCode, 0)
        XCTAssertEqual(try store.load().profiles.first?.github?.login, "sleepycroc")
        XCTAssertFalse(try String(contentsOf: paths.settingsFile, encoding: .utf8).contains(GitHubFixture.token))
        let probe = await execute(status, fixture: GitHubFixture { request in
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(GitHubFixture.token)")
        })
        XCTAssertEqual(probe.stdout, "connected as sleepycroc\nGET /user: OK")
        let rejected = await execute(status, fixture: GitHubFixture(status: 401, body: GitHubFixture.token))
        XCTAssertEqual(rejected.exitCode, 1)
        XCTAssertTrue(rejected.stderr.contains("connected as sleepycroc"))
        let removed = await execute(["disconnect", "--dori", "qa"])
        XCTAssertEqual(removed.exitCode, 0)
        XCTAssertNil(try store.load().profiles.first?.github)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let disconnected = await execute(status, fixture: GitHubFixture { _ in XCTFail("Unexpected probe") })
        XCTAssertEqual(disconnected.stdout, "not connected")
    }

    func testMismatchAndEchoedSecretsNeverPersist() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try prepare()
        let before = try Data(contentsOf: paths.settingsFile)
        for login in ["samsung-ops", GitHubFixture.token] {
            let result = await execute(connect, fixture: GitHubFixture(body: #"{"login":"\#(login)","id":17}"#))
            XCTAssertEqual(result.exitCode, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(try Data(contentsOf: paths.settingsFile) == before)
        }
        let invalid = await execute(connect + ["--token", GitHubFixture.token])
        XCTAssertEqual(invalid.exitCode, 64)
    }

    func testExpectedLoginIsComparedLiterally() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try prepare()
        let before = try Data(contentsOf: paths.settingsFile)
        for login in [" SleepyCroc ", "sleepy croc!"] {
            let result = await execute(["connect", "--dori", "qa", "--login", login])
            XCTAssertEqual(result.exitCode, 1)
            XCTAssertTrue(result.stderr.hasSuffix(GitHubError.identityMismatch.localizedDescription), result.stderr)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(try Data(contentsOf: paths.settingsFile) == before)
        }
    }

    func testDuplicateLoginRejectedAndPreviousCredentialsPreserved() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try prepare()
        try store.update(id: "other") { profile in
            var updated = profile
            updated.github = GitHubSettings(login: "SLEEPYCROC")
            return updated
        }
        var duplicate = try store.load()
        duplicate.profiles[0].github = GitHubSettings(login: "sleepycroc")
        XCTAssertThrowsError(try store.validate(duplicate)) {
            XCTAssertEqual($0 as? SettingsValidationError, .sharedGitHubLogin)
        }
        let refused = await execute(connect)
        XCTAssertEqual(refused.exitCode, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let initial = await execute(["connect", "--login", "original", "--dori", "qa"],
                                    fixture: GitHubFixture(body: #"{"login":"original","id":23}"#))
        XCTAssertEqual(initial.exitCode, 0)
        let change = await execute(connect, token: "github_pat_replacement")
        XCTAssertEqual(change.exitCode, 1)
        XCTAssertEqual(try store.load().profiles.first?.github?.login, "original")
        XCTAssertTrue(try GitHubCredentialStore(paths: paths, profileId: "qa").load() == GitHubFixture.token)
    }

    func testSettingsWithoutGitHubRoundTripByteForByte() throws {
        let original = Data(("""
        {"hotkey":{"keyCode":49,"modifiers":2048},"profiles":[{"configPath":"/qa/config.json",
        "delivery":{"type":"inboundFile"},"id":"qa","name":"QA","runtime":"hc","workingDirectory":"/qa"}],
        "speechLocale":"en-US","voice":{"autoSend":true,"recognition":{"type":"system"},
        "speakReplies":true,"speech":{"type":"system"}}}
        """).replacingOccurrences(of: "\n", with: "").utf8)
        let settings = try JSONDecoder().decode(DockSettings.self, from: original)
        XCTAssertNil(settings.profiles.first?.github)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        XCTAssertEqual(try encoder.encode(settings), original)
    }
}
