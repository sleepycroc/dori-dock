import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testDisabledImportKeepsOriginalApprovalThreadAfterNoOpAndEditElsewhere() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        let earlier = try ThreadService(profile: profile, paths: paths, now: { .distantPast })
        let later = try ThreadService(profile: profile, paths: paths, now: { .distantFuture })
        let importing = try earlier.send(text: "Import", source: .text)
        let other = try earlier.send(text: "Review", source: .text)
        let file = paths.root.appendingPathComponent("mode.json")
        try SlackMode.ownerDefault.exported().write(to: file)
        let result = await command(["mode", "import", "--file", file.path, "--thread", importing])
        let mode = try JSONDecoder().decode(SlackMode.self, from: Data(result.stdout.utf8))

        func approve(_ args: [String], in thread: String) async throws -> CLIResult {
            let request = await command(["mode"] + args + ["--thread", thread])
            let draft = try JSONDecoder().decode(PendingMode.self, from: Data(request.stdout.utf8))
            _ = try later.send(text: "Approved", source: .text, threadId: thread)
            return await command(["mode", "confirm", "--thread", thread, "--draft", draft.id])
        }
        for change in [["disable", mode.id], ["draft", "--mode-id", mode.id, "--does", "Report dates"]] {
            let changed = try await approve(change, in: other)
            XCTAssertEqual(changed.exitCode, 0, changed.stderr)
            let denied = try await approve(["enable", mode.id], in: other)
            XCTAssertEqual(denied.exitCode, 64)
            XCTAssertEqual(try settings.load().profiles.first?.slack?.modes.last?.enabled, false)
        }
        let accepted = try await approve(["enable", mode.id], in: importing)
        XCTAssertEqual(accepted.exitCode, 0, accepted.stderr)
        let saved = try XCTUnwrap(settings.load().profiles.first?.slack?.modes.last)
        XCTAssertTrue(saved.enabled)
        XCTAssertEqual(saved.does, "Report dates")
    }
}
