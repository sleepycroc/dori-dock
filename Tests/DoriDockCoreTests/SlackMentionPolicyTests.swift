import DoriDockCore
import XCTest

final class SlackMentionPolicyTests: XCTestCase {
    private var slack: SlackSettings {
        var settings = SlackSettings(appName: "Helper", ownerName: "Lee")
        settings.ownerMention.enabled = true
        settings.ownerMention.ownerUserId = "U3"
        return settings
    }

    func testLeadRoutesPolicyAndMentionChangesToCurrentProfileAndThread() {
        let profile = DoriProfile(id: "team", name: "Team", workingDirectory: "~", slack: slack)
        let lead = LeadInstructions.generate(profile: profile, cliPath: "dori-dock")
        XCTAssertTrue(lead.contains("slack policy --dori 'team' --thread <threadId>"))
        XCTAssertTrue(lead.contains("slack mention --dori 'team' --thread <threadId>"))
        for action in ["post", "edit", "posts", "settings"] {
            XCTAssertTrue(lead.contains("slack \(action) --dori 'team'"))
        }
        XCTAssertTrue(lead.contains("--work-type <name>"))
    }

    func testPolicyRedactsUnvalidatedRulesButKeepsOrdinaryLineBreaks() {
        var value = slack
        value.ownerMode.does = "Internal\nxoxb-sentinel"
        XCTAssertFalse(value.policy.contains("xoxb-sentinel"))
        value.ownerMode.does = "Only confirmed dates.\nInclude the timezone."
        XCTAssertTrue(value.policy.contains(value.ownerMode.does))
    }

    func testOnlyAnswerModeInstructsAnOnBehalfDisclosure() {
        var value = slack
        value.ownerMode.replyMode = .notifyOnly
        XCTAssertFalse(value.policy.contains("behalf"))
        value.ownerMode.replyMode = .answerAndNotify
        XCTAssertTrue(value.policy.contains("on behalf of Lee"))
    }

    func testLookupDepthChangesInstructions() {
        var value = slack
        value.ownerMode.lookup = .knownContext
        let known = value.policy
        value.ownerMode.lookup = .lookUp
        XCTAssertNotEqual(known, value.policy)
    }

    func testDraftHandoffDiffersFromPassingAsIs() {
        var value = slack
        value.ownerMode.handoff = .passAsIs
        let pass = value.policy
        value.ownerMode.handoff = .firstDraft
        XCTAssertNotEqual(pass, value.policy)
    }

    func testOwnerApprovalChangesDraftInstructions() {
        var value = slack
        value.ownerMode.handoff = .firstDraft
        value.ownerMode.draftNeedsOwnerOK = true
        let approval = value.policy
        value.ownerMode.draftNeedsOwnerOK = false
        XCTAssertNotEqual(approval, value.policy)
    }
}
