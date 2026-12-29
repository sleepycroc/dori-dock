import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testGitHubWatchStartsAtConfirmationNotDraft() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.configPath = paths.root.appendingPathComponent("config.json").path
        let app = try await service()
        let id = try app.threads.send(text: "Watch", source: .text)
        let key = try draft(["rule", "add", "--when", "github.pr.opened", "--origin", "o/a",
                             "--action", "watch"], in: id)
        let pending = try XCTUnwrap(settings.load().profiles.first?.blocks?.pending.first)
        guard case .rule(_, let proposed?, _) = pending.change else { return XCTFail("Missing rule") }
        XCTAssertNil(proposed.createdAt)
        try app.threads.send(text: "ok", source: .text, threadId: id)
        XCTAssertEqual(block(["rule", "confirm", "--draft", key], id).exitCode, 0)
        let created = try XCTUnwrap(settings.load().profiles.first?.blocks?.rules.first?.createdAt)
        XCTAssertGreaterThanOrEqual(created, pending.createdAt)
    }

    private func block(_ args: [String], _ thread: String? = nil, profile: String = "a") -> CLIResult {
        DockCLI(paths: paths).run(args + ["--dori", profile] + (thread.map { ["--thread", $0] } ?? []))
    }

    private func draft(_ args: [String], in id: String) throws -> String {
        let result = block([args[0], "draft"] + args.dropFirst(), id)
        XCTAssertEqual(result.exitCode, 0, result.stderr)
        XCTAssertTrue(result.stdout.hasPrefix("Draft "))
        XCTAssertFalse(result.stdout.contains("\n"))
        return try XCTUnwrap(result.stdout.dropFirst(6).split(separator: ":").first.map(String.init))
    }

    private func approve(_ args: [String], in id: String, app: SlackService) throws {
        let key = try draft(args, in: id)
        try app.threads.send(text: "ok", source: .text, threadId: id)
        let result = block([args[0], "confirm", "--draft", key], id)
        XCTAssertEqual(result.exitCode, 0, result.stderr)
    }

    func testCommandDraftDetectsSwappedRoutesButPlacementIsIndependent() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.configPath = paths.root.appendingPathComponent("config.json").path
        profile.slack?.capabilities.ownerCommands.appMention = false
        let app = try await service()
        let id = try app.threads.send(text: "Commands", source: .text)
        let rule = DefaultRule.command.rawValue
        let toggle = try draft(["rule", "disable", "--rule", rule], in: id)
        try settings.update(id: "a") { saved in
            var next = saved
            next.slack?.capabilities.ownerCommands.directMessage = false
            next.slack?.capabilities.ownerCommands.appMention = true
            return next
        }
        try app.threads.send(text: "ok", source: .text, threadId: id)
        let before = try settings.load().profiles
        XCTAssertEqual(block(["rule", "confirm", "--draft", toggle], id).exitCode, 64)
        XCTAssertEqual(try settings.load().profiles, before)

        let placement = try draft(["rule", "edit", "--rule", rule, "--placement", "newConversation"], in: id)
        try settings.update(id: "a") { saved in
            var next = saved
            next.slack?.capabilities.ownerCommands.appMention = false
            return next
        }
        try app.threads.send(text: "ok", source: .text, threadId: id)
        XCTAssertEqual(block(["rule", "confirm", "--draft", placement], id).exitCode, 0)
        let saved = try XCTUnwrap(settings.load().profiles.first)
        XCTAssertEqual(saved.blocks?.defaults[rule]?.placement, .newConversation)
        XCTAssertEqual(saved.slack?.capabilities.ownerCommands.appMention, false)
    }

    func testBlockApprovalIsScopedFreshAndSingleUse() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.configPath = paths.root.appendingPathComponent("config.json").path
        let app = try await service()
        let id = try app.threads.send(text: "Draft", source: .text)
        let other = try app.threads.send(text: "Other", source: .text)
        let second = DoriProfile(id: "b", name: "Other", workingDirectory: paths.root.path,
                                 configPath: paths.root.appendingPathComponent("other.json").path,
                                 stateDirOverride: paths.root.appendingPathComponent("state-b").path)
        try settings.add(second)
        try await app.ingest(event())
        let requester = try XCTUnwrap(app.threads.store.slackThreads().first?.threadId)
        let args = ["add", "--when", "slack.appMention", "--sender", "U1", "--sender", "U2",
                    "--origin", "C1", "--action", "notifyOnly", "--does", "Tell me\nprivately"]
        let before = block(["rule", "list", "--json"]).stdout
        XCTAssertEqual(block(["rule", "draft"] + args, requester).exitCode, 64)
        let key = try draft(["rule"] + args, in: id)
        XCTAssertEqual(block(["rule", "list", "--json"]).stdout, before)
        let confirm = ["rule", "confirm", "--draft", key]
        try app.threads.send(text: "ok", source: .text, threadId: other)
        try app.threads.reply(threadId: id, text: "Please confirm")
        for thread in [id, other, requester] { XCTAssertEqual(block(confirm, thread).exitCode, 64) }
        XCTAssertEqual(block(confirm, id, profile: "b").exitCode, 64)
        try app.threads.send(text: "ok", source: .text, threadId: id)
        XCTAssertEqual(block(confirm, "dock:" + id).exitCode, 0)
        XCTAssertEqual(block(confirm, id).exitCode, 64)
        let saved = try settings.load()
        XCTAssertEqual(saved.profiles.last, second)
        let rule = try XCTUnwrap(saved.profiles.first?.blocks?.rules.first)
        XCTAssertEqual(rule.conditions.senders, ["U1", "U2"])
        let stale = try draft(["rule", "disable", "--rule", rule.id], in: id)
        try settings.update(id: "a") { current in
            var next = current
            next.blocks?.rules[0].name = "Updated"
            return next
        }
        try app.threads.send(text: "ok", source: .text, threadId: id)
        XCTAssertEqual(block(["rule", "confirm", "--draft", stale], id).exitCode, 64)
        XCTAssertEqual(try settings.load().profiles.first?.blocks?.rules.first?.name, "Updated")
        try approve(["rule", "remove", "--rule", rule.id], in: id, app: app)
        XCTAssertEqual(block(["rule", "list", "--json"]).stdout, before)
    }

    func testBlockViewsStatusesAndThreadActions() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.configPath = paths.root.appendingPathComponent("config.json").path
        let app = try await service()
        let id = try app.threads.send(text: "Views", source: .text)
        try approve(["status", "add", "--name", "Review"], in: id, app: app)
        let status = try XCTUnwrap(settings.load().profiles.first?.blocks?.statuses.first)
        try approve(["view", "add", "--name", "By repo", "--group-by", "repo:", "--days", "3",
                     "--status", "custom:" + status.id, "--source", "github"], in: id, app: app)
        let view = try XCTUnwrap(settings.load().profiles.first?.blocks?.views?.last)
        XCTAssertEqual(view.filter.lastDays, 3)
        try approve(["view", "move", "--view", view.id, "--position", "1"], in: id, app: app)
        try approve(["view", "remove", "--view", "main"], in: id, app: app)
        let views = try XCTUnwrap(settings.load().profiles.first?.blocks?.effectiveViews)
        XCTAssertEqual(views.first, view)
        XCTAssertFalse(views.contains { $0.id == "main" })
        XCTAssertEqual(block(["thread", "status", "--set", status.id], id).exitCode, 0)
        XCTAssertEqual(block(["thread", "placement", "--set", "slackDori"], id).exitCode, 0)
        XCTAssertEqual(try app.threads.store.thread(id: id)?.customStatus, status.id)
        XCTAssertEqual(try app.threads.store.thread(id: id)?.placement, .slackDori)
        XCTAssertEqual(block(["thread", "status", "--set", "none"], id).exitCode, 0)
        XCTAssertNil(try app.threads.store.thread(id: id)?.customStatus)
        try approve(["rule", "edit", "--rule", "default.work-request", "--action", "workNow"], in: id, app: app)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.capabilities.requests.defaultAction, .now)
    }

    func testViewStatusAndGroupByInputsStayLiteral() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.configPath = paths.root.appendingPathComponent("config.json").path
        let app = try await service()
        let id = try app.threads.send(text: "Views", source: .text)
        XCTAssertEqual(block(["view", "draft", "edit", "--view", "main", "--status", " done "], id).exitCode, 64)
        try approve(["view", "edit", "--view", "main", "--status", "done", "--status", "done",
                     "--group-by", " none "], in: id, app: app)
        let main = try XCTUnwrap(settings.load().profiles.first?.blocks?.views?.first { $0.id == "main" })
        XCTAssertEqual(main.filter.statuses, ["done", "done"])
        XCTAssertEqual(main.groupByLabelPrefix, " none ")
    }

    func testBlockSlackCommandRequiresCurrentCapability() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.configPath = paths.root.appendingPathComponent("config.json").path
        let app = try await linkedService()
        try await app.ingest(question("<@U0> Views", user: "U3"))
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let key = try draft(["status", "add", "--name", "Review"], in: id)
        try await app.ingest(question("<@U0> ok", ts: "4102444800", user: "U3"))
        let confirm = ["status", "confirm", "--draft", key]
        for enabled in [false, true] {
            try settings.update(id: "a") { original in
                var next = original
                next.slack?.capabilities.settingsFromSlack = enabled
                return next
            }
            XCTAssertEqual(block(confirm, id).exitCode, enabled ? 0 : 64)
        }
    }
}
