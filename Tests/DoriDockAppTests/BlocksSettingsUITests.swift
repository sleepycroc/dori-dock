import AppKit
import DoriDockCore
@testable import DoriDockApp
import Foundation
import SwiftUI
import Testing

private struct HostedRulesFormView: View {
    @ObservedObject var harness: HostedBlocksHarness

    var body: some View {
        Form {
            RulesSection(
                form: $harness.form,
                baselineOwnerMention: $harness.baselineOwnerMention,
                state: $harness.rulesState,
                savedProfile: harness.savedProfile,
                store: harness.wrappedStore,
                presentsModals: false
            )
            PendingDraftsSection(drafts: (harness.savedProfile?.blocks ?? harness.form.blocks)?.pending ?? [])
        }
        .formStyle(.grouped)
    }
}

private struct HostedRuleEditorView: View {
    @ObservedObject var harness: HostedBlocksHarness

    var body: some View {
        if harness.rulesState.activeDraft != nil {
            RuleEditorSheet(
                draft: Binding(
                    get: { harness.rulesState.activeDraft ?? .blank() },
                    set: { harness.rulesState.activeDraft = $0 }
                ),
                onCancel: { harness.rulesState.cancelActiveDraft() },
                onDone: {
                    _ = harness.rulesState.commitActiveDraft(
                        into: &harness.form,
                        baselineOwnerMention: &harness.baselineOwnerMention,
                        store: harness.wrappedStore
                    )
                }
            )
        }
    }
}

@MainActor
@Suite(.serialized)
struct BlocksSettingsUITests {
    @Test func defaultRulesReflectSettingsAndWriteThroughToSlackSettings() throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }

        let harness = HostedBlocksHarness(profile: try fixture.work(), store: fixture.blocksStore)
        let hosted = OffscreenSettingsHost.render(HostedRulesFormView(harness: harness), width: 660, height: 1100)
        defer { OffscreenSettingsHost.close(hosted) }

        let initialTexts = OffscreenSettingsHost.renderedStrings(in: hosted.view)
        for expected in try fixture.work().defaultRules {
            #expect(initialTexts.contains(expected.name))
            #expect(initialTexts.contains(expected.summary))
        }
        #expect(OffscreenSettingsHost.popupButtons(in: hosted.view).count == 7)
        let ruleSwitches = OffscreenSettingsHost.switches(in: hosted.view)
        #expect(ruleSwitches.count == 5)
        #expect(ruleSwitches.map(\.state) == [.on, .off, .on, .on, .on])

        #expect(harness.rulesState.setDefaultRule(
            .owner,
            enabled: true,
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(try fixture.work().slack?.ownerMention.enabled == true)
        #expect(OffscreenSettingsHost.switches(in: hosted.view)[1].state == .on)

        #expect(harness.rulesState.setDefaultRule(
            .work,
            action: "decline",
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(try fixture.work().slack?.capabilities.requests.defaultAction == .decline)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains(
            "Work request slack.appMention → decline/slackDori"
        ))
    }

    @Test func userRuleAddEditToggleRemoveAndCliConfirmedRuleSurviveReloadAndPendingDraftsRender() throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }

        let harness = HostedBlocksHarness(profile: try fixture.work(), store: fixture.blocksStore)
        let hosted = OffscreenSettingsHost.render(HostedRulesFormView(harness: harness), width: 660, height: 1400)
        defer { OffscreenSettingsHost.close(hosted) }

        harness.rulesState.beginAdding()
        do {
            let editor = OffscreenSettingsHost.render(HostedRuleEditorView(harness: harness), width: 520, height: 560)
            defer { OffscreenSettingsHost.close(editor) }
            harness.rulesState.activeDraft?.rule.name = "PR review"
            harness.rulesState.activeDraft?.rule.when = .prOpened
            harness.rulesState.activeDraft?.sendersText = "octocat"
            harness.rulesState.activeDraft?.originsText = "sleepycroc/dori-dock"
            harness.rulesState.activeDraft?.requesterChoice = .other
            harness.rulesState.activeDraft?.rule.action = .workNow
            harness.rulesState.activeDraft?.rule.placement = .newConversation
            harness.rulesState.activeDraft?.doesInput = String(repeating: "r", count: 520)
            #expect(harness.rulesState.commitActiveDraft(
                into: &harness.form,
                baselineOwnerMention: &harness.baselineOwnerMention,
                store: harness.wrappedStore
            ))
        }
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)

        let added = try #require(try fixture.work().blocks?.rules.first)
        #expect(added.name == "PR review")
        #expect(added.when == .prOpened)
        #expect(added.conditions.senders == ["octocat"])
        #expect(added.conditions.origins == ["sleepycroc/dori-dock"])
        #expect(added.conditions.requester == .other)
        #expect(added.action == .workNow)
        #expect(added.placement == .newConversation)
        #expect(added.does.count == 500)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains(added.summary))

        let thread = try fixture.newThread()
        let draftLine = try fixture.runBlock(
            ["rule", "draft", "add", "--name", "CLI alert", "--when", "slack.appMention", "--origin", "C01DEV", "--action", "notifyOnly"],
            thread: thread
        )
        let draftId = try #require(draftLine.dropFirst(6).split(separator: ":").first.map(String.init))

        try harness.reload(from: fixture.store)
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains(draftLine))

        try fixture.approve(thread)
        _ = try fixture.runBlock(["rule", "confirm", "--draft", draftId], thread: thread)

        try harness.reload(from: fixture.store)
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        let cliRule = try #require(try fixture.work().blocks?.rules.first { $0.name == "CLI alert" })
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains(cliRule.summary))

        harness.rulesState.beginEditing(added)
        harness.rulesState.activeDraft?.doesInput = "Review security and tests"
        #expect(harness.rulesState.commitActiveDraft(
            into: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        #expect(harness.rulesState.setUserRuleEnabled(
            false,
            id: added.id,
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        let rulesAfterEdit = try #require(try fixture.work().blocks?.rules)
        #expect(rulesAfterEdit.count == 2)
        #expect(rulesAfterEdit.first(where: { $0.id == added.id })?.does == "Review security and tests")
        #expect(rulesAfterEdit.first(where: { $0.id == added.id })?.enabled == false)
        #expect(rulesAfterEdit.contains(where: { $0.id == cliRule.id }))

        var staleForm = ProfileForm(try fixture.work())
        staleForm.name = "Work Renamed"
        staleForm.blocks = nil
        var baseline = staleForm.slack?.ownerMention ?? SlackOwnerMention()
        try SlackProfileEditorState.saveProfile(
            form: &staleForm, baselineOwnerMention: &baseline, editing: true, store: fixture.store
        )
        #expect(try fixture.work().name == "Work Renamed")
        #expect(try fixture.work().blocks?.rules.count == 2)

        #expect(harness.rulesState.removeUserRule(
            id: added.id,
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        #expect(try fixture.work().blocks?.rules.map(\.id) == [cliRule.id])
    }
}
