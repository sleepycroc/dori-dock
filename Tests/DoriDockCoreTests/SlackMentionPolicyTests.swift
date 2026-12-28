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
    }

    func testPolicyRedactsUnvalidatedRulesButKeepsOrdinaryLineBreaks() {
        var value = slack
        value.ownerMention.rules = "Internal\nxoxb-sentinel"
        XCTAssertFalse(value.policy.contains("xoxb-sentinel"))
        value.ownerMention.rules = "Only confirmed dates.\nInclude the timezone."
        XCTAssertTrue(value.policy.contains(value.ownerMention.rules))
    }

    func testOnlyAnswerModeInstructsAnOnBehalfDisclosure() {
        var value = slack
        value.ownerMention.replyMode = .notifyOnly
        XCTAssertFalse(value.policy.contains("behalf"))
        value.ownerMention.replyMode = .answerAndNotify
        XCTAssertTrue(value.policy.contains("on behalf of Lee"))
    }

    func testLookupDepthChangesInstructions() {
        var value = slack
        value.ownerMention.lookup = .knownContext
        let known = value.policy
        value.ownerMention.lookup = .lookUp
        XCTAssertNotEqual(known, value.policy)
    }

    func testDraftHandoffDiffersFromPassingAsIs() {
        var value = slack
        value.ownerMention.handoff = .passAsIs
        let pass = value.policy
        value.ownerMention.handoff = .firstDraft
        XCTAssertNotEqual(pass, value.policy)
    }

    func testOwnerApprovalChangesDraftInstructions() {
        var value = slack
        value.ownerMention.handoff = .firstDraft
        value.ownerMention.draftNeedsOwnerOK = true
        let approval = value.policy
        value.ownerMention.draftNeedsOwnerOK = false
        XCTAssertNotEqual(approval, value.policy)
    }
}
