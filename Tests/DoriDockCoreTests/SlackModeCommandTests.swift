import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    private func ownerMessage(_ thread: String? = nil) throws -> String {
        let time = thread == nil ? Date.distantPast : Date.distantFuture
        let threads = try ThreadService(profile: profile, paths: paths, now: { time })
        return try threads.send(text: thread == nil ? "Make a mode" : "Confirmed", source: .text, threadId: thread)
    }

    func testModeDraftRequiresLaterOwnerInSameThreadAndCannotBeReplayed() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = try await service()
        let thread = try ownerMessage()
        let other = try ownerMessage()
        let draft = await command(["mode", "draft", "--thread", "dock:" + thread, "--name", "Dates",
                                   "--situation", "appMention", "--when", "Asked about dates", "--does", "Be brief",
                                   "--reply", "notify", "--channels", "C1,G2", "--lookup", "known"])
        XCTAssertEqual(draft.exitCode, 0, draft.stderr)
        let pending = try JSONDecoder().decode(PendingMode.self, from: Data(draft.stdout.utf8))
        let confirm = ["mode", "confirm", "--draft", pending.id, "--thread"]
        _ = try ownerMessage(other)
        let reply = await DockCLI(paths: paths).execute(["reply", "--dori", "a", "--thread", thread, "--text", "Draft"])
        XCTAssertEqual(reply.exitCode, 0)
        for ref in [thread, other] {
            let denied = await command(confirm + [ref])
            XCTAssertEqual(denied.exitCode, 64)
        }
        XCTAssertEqual(try settings.load().profiles.first?.slack?.modes, [.ownerDefault])
        _ = try ownerMessage(thread)
        let saved = await command(confirm + [thread])
        XCTAssertEqual(saved.exitCode, 0, saved.stderr)
        let mode = try XCTUnwrap(settings.load().profiles.first?.slack?.modes.last)
        XCTAssertEqual(mode.name, "Dates")
        XCTAssertEqual(mode.channels, ["C1", "G2"])
        XCTAssertEqual(mode.lookup, .knownContext)
        XCTAssertEqual(mode.replyMode, .notifyOnly)
        let replay = await command(confirm + [thread])
        XCTAssertEqual(replay.exitCode, 64)
    }

    func testStaleEditCannotUndoLaterMentionChanges() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        _ = try await service()
        let thread = try ownerMessage()
        let draft = await command(["mode", "draft", "--thread", thread, "--mode-id", "owner-mention-default",
                                   "--from-template", "answer-directly"])
        let pending = try JSONDecoder().decode(PendingMode.self, from: Data(draft.stdout.utf8))
        XCTAssertEqual(pending.mode.replyMode, .answerAndNotify)
        let other = try ownerMessage()
        let edit = await command(["mention", "--thread", other, "--rules", "Keep this"])
        _ = try await approveMention(edit, in: other)
        _ = try ownerMessage(thread)
        let stale = await command(["mode", "confirm", "--thread", thread, "--draft", pending.id])
        XCTAssertEqual(stale.exitCode, 64)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMode.does, "Keep this")
    }

    func testSlackAndMissingThreadsCannotChangeModesAndBuiltInCannotBeRemoved() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        try await app.ingest(event())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let own = try ownerMessage()
        let builtin = "owner-mention-default"
        for ref in [[], ["--thread", "missing"], ["--thread", id]] {
            for action in [["draft", "--from-template", "notify-only"], ["confirm", "--draft", "missing"],
                           ["enable", builtin], ["disable", builtin], ["remove", builtin], ["import", "--file", "missing"]] {
                let result = await command(["mode"] + action + ref)
                XCTAssertEqual(result.exitCode, 64)
                XCTAssertTrue(result.stderr.contains("non-Slack"))
            }
        }
        let remove = await command(["mode", "remove", builtin, "--thread", own])
        XCTAssertEqual(remove.exitCode, 64)
        XCTAssertTrue(remove.stdout.isEmpty)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.modes, [.ownerDefault])
    }

    func testDisableKeepsNotifyOnlyUntilNewerOwnerMessageAndConfirm() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var fallback = try XCTUnwrap(SlackMode.templates.first { $0.id == "answer-directly" })
        fallback.situation = .ownerMention
        profile.slack?.modes.append(fallback)
        let app = try await linkedService()
        try await app.ingest(question())
        let slack = try XCTUnwrap(app.threads.store.threads().first?.id)
        let own = try ownerMessage()
        let disable = await command(["mode", "disable", "owner-mention-default", "--thread", own])
        XCTAssertEqual(disable.exitCode, 64)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMode.enabled, true)
        let reply = await command(["reply", "--thread", slack, "--text", "Answer"])
        XCTAssertEqual(reply.exitCode, 64)
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
        let pending = try JSONDecoder().decode(PendingMode.self, from: Data(disable.stdout.utf8))
        let confirm = ["mode", "confirm", "--thread", own, "--draft", pending.id]
        let denied = await command(confirm)
        XCTAssertEqual(denied.exitCode, 64)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMode.enabled, true)
        _ = try ownerMessage(own)
        let applied = await command(confirm)
        XCTAssertEqual(applied.exitCode, 0, applied.stderr)
        let list = await command(["mode", "list"])
        let modes = try JSONDecoder().decode([SlackMode].self, from: Data(list.stdout.utf8))
        XCTAssertEqual(modes.map(\.enabled), [false, true])
        let allowed = await command(["reply", "--thread", slack, "--text", "Answer"])
        XCTAssertEqual(allowed.exitCode, 0, allowed.stderr)
    }

    func testEnableAndRemoveRequireSeparateConfirmedDrafts() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        var mode = try XCTUnwrap(SlackMode.templates.first)
        mode.enabled = false
        profile.slack?.modes.append(mode)
        try settings.save(.init(profiles: [profile]))
        for action in ["enable", "remove"] {
            let own = try ownerMessage()
            let request = await command(["mode", action, mode.id, "--thread", own])
            XCTAssertEqual(request.exitCode, 64)
            XCTAssertEqual(try settings.load().profiles.first?.slack?.modes, [.ownerDefault, mode])
            let pending = try JSONDecoder().decode(PendingMode.self, from: Data(request.stdout.utf8))
            let confirm = ["mode", "confirm", "--thread", own, "--draft", pending.id]
            let denied = await command(confirm)
            XCTAssertEqual(denied.exitCode, 64)
            XCTAssertEqual(try settings.load().profiles.first?.slack?.modes, [.ownerDefault, mode])
            _ = try ownerMessage(own)
            let applied = await command(confirm)
            XCTAssertEqual(applied.exitCode, 0, applied.stderr)
            mode.enabled = true
        }
        XCTAssertEqual(try settings.load().profiles.first?.slack?.modes, [.ownerDefault])
    }

    func testImportedModeIsIsolatedDisabledAndNeedsOwnerConfirmation() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let source = DoriProfile(id: "b", name: "Other", workingDirectory: "~", configPath: "~/other.json",
                                 slack: .init(appName: "Other", ownerName: "Other"))
        try settings.save(.init(profiles: [profile, source]))
        let own = try ownerMessage()
        let file = paths.root.appendingPathComponent("mode.json")
        let export = await DockCLI(paths: paths).execute(["slack", "mode", "--dori", "b", "export",
                                                        "owner-mention-default", "--out", file.path])
        XCTAssertEqual(export.exitCode, 0, export.stderr)
        let json = try String(contentsOf: file, encoding: .utf8)
        for key in ["id", "builtIn", "enabled", "imported"] { XCTAssertFalse(json.contains("\"\(key)\"")) }
        let load = await command(["mode", "import", "--thread", own, "--file", file.path])
        XCTAssertEqual(load.exitCode, 0, load.stderr)
        let mode = try JSONDecoder().decode(SlackMode.self, from: Data(load.stdout.utf8))
        XCTAssertNotEqual(mode.id, "owner-mention-default")
        XCTAssertFalse(mode.enabled)
        XCTAssertFalse(mode.builtIn)
        XCTAssertTrue(mode.imported)
        let enable = ["mode", "enable", mode.id, "--thread", own]
        let request = await command(enable)
        XCTAssertEqual(request.exitCode, 64)
        let pending = try JSONDecoder().decode(PendingMode.self, from: Data(request.stdout.utf8))
        let confirm = ["mode", "confirm", "--draft", pending.id, "--thread", own]
        let denied = await command(confirm)
        XCTAssertEqual(denied.exitCode, 64)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.modes.last?.enabled, false)
        _ = try ownerMessage(own)
        let accepted = await command(confirm)
        XCTAssertEqual(accepted.exitCode, 0, accepted.stderr)
        let saved = try settings.load()
        XCTAssertEqual(saved.profiles.last, source)
        XCTAssertEqual(saved.profiles.first?.slack?.modes.last?.enabled, true)
        let other = try ownerMessage()
        let remove = await command(["mode", "remove", mode.id, "--thread", other])
        XCTAssertEqual(remove.exitCode, 64)
        let removal = try JSONDecoder().decode(PendingMode.self, from: Data(remove.stdout.utf8))
        _ = try ownerMessage(other)
        let removed = await command(["mode", "confirm", "--thread", other, "--draft", removal.id])
        XCTAssertEqual(removed.exitCode, 0, removed.stderr)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.modes, [.ownerDefault])
    }

    func testInvalidFilesAndTokenShapedDraftDoNotChangeSettings() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        let own = try ownerMessage()
        let file = paths.root.appendingPathComponent("mode.json")
        let template = try XCTUnwrap(SlackMode.templates.first)
        let valid = String(decoding: try template.exported(), as: UTF8.self)
        for (key, bad) in [("ownerMention", "unknown"), ("Notify only", "xapp-invalid"),
                           ("Notify only", String(repeating: "a", count: 101)), ("\"channels\" : [", "\"channels\" : [\"D1\""),
                           ("\"doriDockMode\" : 1", "\"doriDockMode\" : 2")] {
            let invalid = valid.replacingOccurrences(of: key, with: bad)
            XCTAssertNotEqual(invalid, valid)
            try Data(invalid.utf8).write(to: file)
            let result = await command(["mode", "import", "--thread", own, "--file", file.path])
            XCTAssertEqual(result.exitCode, 64)
            XCTAssertFalse(result.stderr.contains("xapp-"))
        }
        let result = await command(["mode", "draft", "--thread", own, "--from-template", "notify-only",
                                    "--does", "xapp-invalid"])
        XCTAssertEqual(result.exitCode, 64)
        XCTAssertFalse((result.stderr + result.stdout).contains("xapp-"))
        XCTAssertEqual(try settings.load().profiles, [profile])
    }

    func testBadSavedEntryDoesNotEraseOtherModes() throws {
        let good = try XCTUnwrap(SlackMode.templates.first)
        let encoded = String(decoding: try JSONEncoder().encode(good), as: UTF8.self)
        let json = """
        {"appName":"App","ownerName":"Me","modes":[null,{},\(encoded),\(encoded),
        \(encoded.replacingOccurrences(of: "notify-only", with: "xapp-invalid"))]}
        """
        let slack = try JSONDecoder().decode(SlackSettings.self, from: Data(json.utf8))
        XCTAssertEqual(slack.modes, [.ownerDefault, good])
    }
}
