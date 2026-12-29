import DoriDockCore
import XCTest

final class SlackSettingsTests: XCTestCase {
    func testSavingTokenShapedOwnerRulesFailsBeforeWriting() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        var profile = DoriProfile(id: "a", name: "A", workingDirectory: "~", slack: .init(appName: "A", ownerName: "B"))
        profile.slack?.ownerMode.does = "Private\nxoxb-sentinel"
        XCTAssertThrowsError(try store.save(.init(profiles: [profile]))) { error in
            XCTAssertEqual(error as? SettingsValidationError, .slackTokenInRules)
            XCTAssertFalse(error.localizedDescription.contains("xoxb-sentinel"))
        }
        XCTAssertTrue(try store.load().profiles.isEmpty)
    }

    func testLegacyAndPartialSlackSettingsKeepConservativeDefaults() throws {
        let old = #"{"appName":"App","ownerName":"Owner","sendAsOwner":true}"#
        let legacy = try JSONDecoder().decode(SlackSettings.self, from: Data(old.utf8))
        XCTAssertTrue(legacy.sendAsOwner)
        XCTAssertFalse(legacy.ownerMention.enabled)
        let json = #"{"appName":"App","ownerName":"Owner","ownerMention":{"groups":{"here":true}}}"#
        let settings = try JSONDecoder().decode(SlackSettings.self, from: Data(json.utf8))
        let mention = settings.ownerMention
        XCTAssertTrue(mention.groups.here)
        XCTAssertFalse(mention.groups.channel)
        XCTAssertEqual(settings.ownerMode.replyMode, .notifyOnly)
        XCTAssertEqual(settings.ownerMode.lookup, .lookUp)
        XCTAssertEqual(settings.ownerMode.handoff, .firstAnalysis)
        XCTAssertEqual(settings.ownerMode.stayOutWhenOwnerReplied, true)
        XCTAssertEqual(settings.ownerMode.answerOnceWhenBothMentioned, true)
        XCTAssertEqual(settings.ownerMode.draftNeedsOwnerOK, true)
    }

    func testOwnerMentionValidationChecksLinkIDsAndRuleLength() throws {
        var p = DoriProfile(id: "a", name: "A", workingDirectory: "~", slack: .init(appName: "A", ownerName: "B"))
        func validate() throws { try store.validate(.init(profiles: [p])) }
        p.slack?.ownerMention.enabled = true
        XCTAssertThrowsError(try validate())
        p.slack?.ownerMention.ownerUserId = "C1"
        XCTAssertThrowsError(try validate())
        p.slack?.ownerMention.ownerUserId = "W1"
        p.slack?.ownerMention.channels = .selected(["D1"])
        XCTAssertThrowsError(try validate())
        p.slack?.ownerMention.channels = .selected(["G1"])
        p.slack?.ownerMode.channelReplyModes = ["#dev": .notifyOnly]
        XCTAssertThrowsError(try validate())
        p.slack?.ownerMode.channelReplyModes = ["C1": .notifyOnly]
        p.slack?.ownerMention.groups.userGroups = ["devs"]
        XCTAssertThrowsError(try validate())
        p.slack?.ownerMention.groups.userGroups = ["S1"]
        p.slack?.ownerMode.does = String(repeating: "a", count: 2000)
        try validate()
        p.slack?.ownerMode.does += "b"
        XCTAssertThrowsError(try validate())
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: SettingsStore {
        SettingsStore(paths: DockPaths(root: root), locations: ProfileLocations(homeDirectory: root.path))
    }

    func testLegacyProfileAndAttachmentDefaultsRoundTrip() throws {
        let legacy = """
        {"id":"work","name":"Work","workingDirectory":"~","configPath":"~/work.json","runtime":"hc"}
        """
        var form = ProfileForm(try JSONDecoder().decode(DoriProfile.self, from: Data(legacy.utf8)))
        XCTAssertNil(form.profile.slack)
        form.attachSlack()
        let slack = try XCTUnwrap(form.profile.slack)
        XCTAssertEqual(slack.ownerName, "Work")
        XCTAssertTrue(slack.enabled && slack.allowWorkRequests && slack.catchUpWhenOffline)
        XCTAssertFalse(slack.sendAsOwner)
        XCTAssertEqual(slack.whoCanAsk, .everyone)
        let c = slack.capabilities
        XCTAssertTrue(c.ownerCommands.appMention && c.ownerCommands.directMessage)
        XCTAssertFalse(c.ownerCommands.untaggedChannel)
        XCTAssertTrue(c.postFirst && c.editOwnMessages && c.settingsFromSlack && c.receipt)
        XCTAssertEqual(c.requests.defaultAction, .todo)
        XCTAssertTrue(c.requests.people.isEmpty && c.requests.channels.isEmpty && c.requests.workTypes.isEmpty)
        XCTAssertEqual(slack.readScope, .invitedChannelsAndDirectMessages)
        let share = slack.sharing
        XCTAssertTrue(share.workInProgress && share.pullRequests && share.deployStatus && share.nextSteps)
        XCTAssertFalse(share.conversationText || share.customerData)
        form.slack?.whoCanAsk = .selectedPeople(["U12", "W45"])
        form.slack?.sharing.deployStatus = false
        try store.save(DockSettings(profiles: [form.profile]))
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertEqual(ProfileForm(try store.load().profiles.first), form)
    }

    func testValidationRefusesSharedIdentityAndMalformedAudience() throws {
        var a = DoriProfile(id: "a", name: "A", workingDirectory: "~", slack: .init(appName: "A", ownerName: "B"))
        a.slack?.appId = "A1"
        a.slack?.botUserId = "U1"
        var b = a
        b.id = "b"
        b.configPath = "~/b.json"
        b.slack?.botUserId = "U2"
        XCTAssertThrowsError(try store.validate(.init(profiles: [a, b]))) {
            XCTAssertEqual($0 as? SettingsValidationError, .sharedSlackApp)
        }
        b.slack?.appId = "A2"
        b.slack?.botUserId = "U1"
        XCTAssertThrowsError(try store.validate(.init(profiles: [a, b])))
        a.slack?.whoCanAsk = .selectedPeople(["U1", "U2 owner"])
        XCTAssertThrowsError(try store.validate(.init(profiles: [a]))) {
            XCTAssertEqual($0 as? SettingsValidationError, .invalidSlackMember)
        }
    }

    func testInvalidRequestKeysCannotBeSaved() throws {
        var p = DoriProfile(id: "a", name: "A", workingDirectory: "~", slack: .init(appName: "A", ownerName: "B"))
        for (key, invalid) in [(\SlackRequestPolicy.people, "x"), (\.channels, "#dev"), (\.workTypes, ""),
                               (\.workTypes, "a\nb"), (\.workTypes, String(repeating: "a", count: 41)),
                               (\.workTypes, "xoxb-sentinel")] {
            p.slack?.capabilities.requests[keyPath: key] = [invalid: .now]
            XCTAssertThrowsError(try store.validate(.init(profiles: [p]))) {
                XCTAssertEqual($0 as? SettingsValidationError, .invalidSlackRequest)
            }
            p.slack?.capabilities.requests = .init()
        }
    }
}
