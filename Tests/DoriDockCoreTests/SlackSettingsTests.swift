import DoriDockCore
import XCTest

final class SlackSettingsTests: XCTestCase {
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
        XCTAssertEqual(slack.whoCanAsk, .members)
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
}
