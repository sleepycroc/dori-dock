import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testStaleBindingPreservesEditsAndStaleEditorCannotOverwriteThem() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let id = try app.threads.send(text: "Notify in dev", source: .text)
        let edited = await command(["mention", "--thread", id, "--channel-reply", "C1=answer"])
        XCTAssertEqual(edited.exitCode, 0, edited.stderr)
        try app.account.bind(app.identity)
        XCTAssertThrowsError(try app.account.saveBehavior(app.account.settings))
        let saved = try XCTUnwrap(settings.load().profiles.first?.slack)
        XCTAssertEqual(saved.ownerMode.replyMode(for: "C1"), .answerAndNotify)
        XCTAssertEqual(saved.botUserId, "U0")
    }

    func testDirectoryVerifiesHumanInBoundTeamAndFiltersMembershipsWithoutLinking() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        profile.slack?.teamId = "T1"
        let account = try await service().account
        let member = try await account.lookupMember("U3", api: api)
        XCTAssertEqual(member.id, "U3")
        XCTAssertEqual(member.label, "Lee")
        for id in ["UBOT", "UOLD", "UOTHER"] {
            do {
                _ = try await account.lookupMember(id, api: api)
                XCTFail("Accepted \(id)")
            } catch let error as SlackError {
                XCTAssertEqual(error, id == "UOTHER" ? .identityMismatch : .inactiveMember)
            }
        }
        let channels = try await account.invitedChannels(api: api)
        XCTAssertEqual(channels.map(\.id), ["C1"])
        let groups = try await account.userGroups(for: member.id, api: api)
        XCTAssertEqual(groups.map(\.handle), ["devs"])
        await transport.removeGroupScope()
        do {
            _ = try await account.userGroups(for: member.id, api: api)
            XCTFail("Expected missing scope")
        } catch SlackError.groupScope {}
        XCTAssertNil(try settings.load().profiles.first?.slack?.ownerMention.ownerUserId)
        let posts = await transport.posts
        XCTAssertTrue(posts.isEmpty)
    }

    func testGroupIDsAndHandlesRequireOwnerMembership() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let id = try app.threads.send(text: "Group mentions", source: .text)
        let args = ["mention", "--thread", id, "--groups"]
        for input in ["S1", "@devs"] {
            let reset = await command(args + ["none"])
            XCTAssertEqual(reset.exitCode, 0)
            let result = await command(args + [input])
            XCTAssertEqual(result.exitCode, 0, result.stderr)
            XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMention.groups.userGroups, ["S1"])
        }
        for input in ["S2", "@ops", "here,S3"] {
            let result = await command(args + [input])
            XCTAssertEqual(result.exitCode, 64, input)
            let groups = try XCTUnwrap(settings.load().profiles.first?.slack?.ownerMention.groups)
            XCTAssertEqual(groups.userGroups, ["S1"])
            XCTAssertFalse(groups.here)
        }
    }

    func testOnlyOwnerThreadCanChangeMentionSettingsAndOnlyForItsProfile() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await linkedService()
        let other = DoriProfile(id: "b", name: "Other", workingDirectory: "~", configPath: "~/other.json",
                                slack: .init(appName: "Other", ownerName: "Other"))
        try settings.save(.init(profiles: [profile, other]))
        try await app.ingest(question())
        let id = try XCTUnwrap(app.threads.store.threads().first?.id)
        let own = try app.threads.send(text: "Update mentions", source: .text)
        for ref in [[], ["--thread", id], ["--thread", "missing"]] {
            let result = await command(["mention", "--enabled", "off"] + ref)
            XCTAssertEqual(result.exitCode, 64)
        }
        XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMention.enabled, true)
        let edit = ["mention", "--thread", "dock:" + own]
        let rules = "Quote only verified dates.\nKeep it short."
        let changed = await command(edit + [
            "--channels", "#dev,G2", "--channel-reply", "#dev=answer,G2=notify",
            "--groups", "here,channel,@devs", "--reply", "notify", "--lookup", "known",
            "--handoff", "draft", "--draft-needs-ok", "off", "--stay-out", "off",
            "--answer-once", "off", "--rules", rules,
        ])
        XCTAssertEqual(changed.exitCode, 0, changed.stderr)
        let config = try settings.load()
        XCTAssertEqual(config.profiles.last, other)
        let mention = try XCTUnwrap(config.profiles.first?.slack?.ownerMention)
        XCTAssertEqual(mention.ownerUserId, "U3")
        XCTAssertEqual(mention.channels, .selected(["C1", "G2"]))
        let mode = try XCTUnwrap(config.profiles.first?.slack?.ownerMode)
        XCTAssertEqual(mode.channelReplyModes, ["C1": .answerAndNotify, "G2": .notifyOnly])
        XCTAssertEqual(mention.groups.userGroups, ["S1"])
        XCTAssertTrue(mention.groups.here && mention.groups.channel)
        XCTAssertEqual(mode.lookup, .knownContext)
        XCTAssertEqual(mode.handoff, .firstDraft)
        XCTAssertEqual(mode.draftNeedsOwnerOK, false)
        XCTAssertEqual(mode.stayOutWhenOwnerReplied, false)
        XCTAssertEqual(mode.answerOnceWhenBothMentioned, false)
        let current = await command(["mention"])
        XCTAssertEqual(current.stdout, changed.stdout)
        XCTAssertFalse(current.stdout.contains("xoxb-"))
        let policy = await command(["policy", "--thread", id])
        XCTAssertTrue(policy.stdout.contains(rules))
        XCTAssertTrue(policy.stdout.contains("Via: owner"))
        XCTAssertTrue(policy.stdout.contains("Mention: personal"))
        XCTAssertTrue(policy.stdout.contains("Effective owner reply mode: answerAndNotify"))
        let reply = await command(["reply", "--thread", id, "--text", "Result"])
        XCTAssertEqual(reply.exitCode, 0, reply.stderr)
        let reset = await command(edit + ["--channel-reply", "C1=default", "--groups", "none",
                                          "--channels", "all", "--clear-rules", "--enabled", "off"])
        XCTAssertEqual(reset.exitCode, 0)
        let updated = try XCTUnwrap(settings.load().profiles.first?.slack?.ownerMention)
        let updatedMode = try XCTUnwrap(settings.load().profiles.first?.slack?.ownerMode)
        XCTAssertEqual(updatedMode.channelReplyModes, ["G2": .notifyOnly])
        XCTAssertEqual(updated.channels, .allInvited)
        XCTAssertEqual(updated.groups, SlackGroupMentions())
        XCTAssertEqual(updatedMode.does, "")
        XCTAssertFalse(updated.enabled)
        XCTAssertEqual(updated.ownerUserId, "U3")
        let fresh = await command(["policy", "--thread", id])
        XCTAssertFalse(fresh.stdout.contains(rules))
    }

    func testCommandCannotLinkOrEnableWithoutOwner() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        let id = try app.threads.send(text: "Settings", source: .text)
        for flags in [["--enabled", "on"], ["--owner", "U3"], ["--channels", "D1"], ["--groups", "@devs"],
                      ["--reply", "maybe"], ["--rules", "xoxb-example"], ["--rules", "text", "--clear-rules"]] {
            let result = await command(["mention", "--thread", id] + flags)
            XCTAssertEqual(result.exitCode, 64, result.stderr)
        }
        XCTAssertEqual(try settings.load().profiles.first?.slack?.ownerMention, SlackOwnerMention())
    }
}
