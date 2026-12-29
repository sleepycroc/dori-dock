import AppKit
import DoriDockCore
@testable import DoriDockApp
import Foundation
import SwiftUI
import Testing

struct HostedRulesFormView: View {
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

struct HostedRuleEditorView: View {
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

struct HostedViewsAndStatusesFormView: View {
    @ObservedObject var harness: HostedBlocksHarness

    var body: some View {
        Form {
            ViewsSection(
                form: $harness.form,
                baselineOwnerMention: $harness.baselineOwnerMention,
                state: $harness.viewsState,
                savedProfile: harness.savedProfile,
                store: harness.wrappedStore,
                presentsModals: false
            )
            StatusesSection(
                form: $harness.form,
                baselineOwnerMention: $harness.baselineOwnerMention,
                state: $harness.statusesState,
                savedProfile: harness.savedProfile,
                store: harness.wrappedStore
            )
        }
        .formStyle(.grouped)
    }
}

struct HostedViewEditorView: View {
    @ObservedObject var harness: HostedBlocksHarness

    var body: some View {
        if harness.viewsState.activeDraft != nil {
            ViewEditorSheet(
                draft: Binding(
                    get: { harness.viewsState.activeDraft ?? .blank() },
                    set: { harness.viewsState.activeDraft = $0 }
                ),
                customStatuses: (harness.savedProfile?.blocks ?? harness.form.blocks)?.statuses ?? [],
                onCancel: { harness.viewsState.cancelActiveDraft() },
                onDone: {
                    _ = harness.viewsState.commitActiveDraft(
                        into: &harness.form,
                        baselineOwnerMention: &harness.baselineOwnerMention,
                        store: harness.wrappedStore
                    )
                }
            )
        }
    }
}

private struct GitHubUserFixture: GitHubTransport {
    let login: String

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.path.hasSuffix("/user"), request.httpMethod == "GET",
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:]) else {
            throw URLError(.badURL)
        }
        return (Data(#"{"login":"\#(login)","id":42}"#.utf8), response)
    }
}

private final class GatedGitHubTransport: GitHubTransport, @unchecked Sendable {
    let arrivals: AsyncStream<Void>
    private let arrived: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var pending: CheckedContinuation<Void, Never>?
    private let login: String

    init(login: String) {
        self.login = login
        (arrivals, arrived) = AsyncStream.makeStream()
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await withCheckedContinuation { continuation in
            lock.withLock { pending = continuation }
            arrived.yield()
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:]) else {
            throw URLError(.badURL)
        }
        return (Data(#"{"login":"\#(login)","id":7}"#.utf8), response)
    }

    func release() {
        lock.withLock { () -> CheckedContinuation<Void, Never>? in
            defer { pending = nil }
            return pending
        }?.resume()
    }
}

private struct HostedGitHubFormView: View {
    let connection: GitHubConnectionModel

    var body: some View {
        Form { GitHubSection(connection: connection) }.formStyle(.grouped)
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

    @Test func viewsRenameDeleteAddMoveFilterAndCustomStatusLifecyclePersist() throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }

        let harness = HostedBlocksHarness(profile: try fixture.work(), store: fixture.blocksStore)
        let hosted = OffscreenSettingsHost.render(
            HostedViewsAndStatusesFormView(harness: harness), width: 660, height: 1400
        )
        defer { OffscreenSettingsHost.close(hosted) }

        // Initially blocks?.views is nil, showing the five defaults
        #expect(try fixture.work().blocks?.views == nil)
        let initialRendered = OffscreenSettingsHost.renderedStrings(in: hosted.view)
        for def in DockBlocks.defaultViews {
            #expect(initialRendered.contains(def.name))
        }

        // Add custom status "Review waiting", rename it to "Needs review"
        harness.statusesState.newStatusName = "Review waiting"
        let addedStatus = try #require(harness.statusesState.addStatus(
            in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, store: harness.wrappedStore
        ))
        #expect(addedStatus.name == "Review waiting")
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("Review waiting"))

        harness.statusesState.beginRenaming(addedStatus)
        harness.statusesState.renameInput = "Needs review"
        #expect(harness.statusesState.commitRename(
            id: addedStatus.id,
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        #expect(try fixture.work().blocks?.statuses.map(\.name) == ["Needs review"])

        // First view edit (deleting a default view "waiting") persists the remaining full list so deleted defaults stay deleted
        #expect(harness.viewsState.deleteView(
            id: "waiting",
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        let persistedAfterFirstDelete = try #require(try fixture.work().blocks?.views)
        #expect(persistedAfterFirstDelete.map(\.id) == ["main", "slackDori", "working", "done"])

        // Rename "main" -> "Primary" through its Edit sheet
        let main = try #require(try fixture.work().blocks?.views?.first)
        harness.viewsState.beginEditing(main)
        harness.viewsState.activeDraft?.view.name = "Primary"
        #expect(harness.viewsState.commitActiveDraft(
            into: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        #expect(try fixture.work().blocks?.views?.first == {
            var renamed = main
            renamed.name = "Primary"
            return renamed
        }())

        // Add View with filter (placement, custom status, source, label, last N days) and group-by prefix
        harness.viewsState.beginAdding()
        do {
            let editor = OffscreenSettingsHost.render(HostedViewEditorView(harness: harness), width: 520, height: 820)
            defer { OffscreenSettingsHost.close(editor) }
            // 2 placements, 3 built-in statuses, 1 custom status, 3 sources.
            #expect(OffscreenSettingsHost.checkboxes(in: editor.view).count == 9)
            harness.viewsState.activeDraft?.statuses = ["working", "custom:" + addedStatus.id]
            harness.viewsState.activeDraft?.view.name = "Repo reviews"
            harness.viewsState.activeDraft?.placements = [.main]
            harness.viewsState.activeDraft?.sources = [.github]
            harness.viewsState.activeDraft?.labelsText = "repo:"
            harness.viewsState.activeDraft?.lastDaysText = "14"
            harness.viewsState.activeDraft?.groupByText = "repo:"
            #expect(harness.viewsState.commitActiveDraft(
                into: &harness.form,
                baselineOwnerMention: &harness.baselineOwnerMention,
                store: harness.wrappedStore
            ))
        }
        let addedView = try #require(try fixture.work().blocks?.views?.last)
        #expect(addedView.name == "Repo reviews")
        #expect(addedView.filter.placements == [.main])
        #expect(addedView.filter.statuses == ["working", "custom:" + addedStatus.id])
        #expect(addedView.filter.sources == [.github])
        #expect(addedView.filter.labels == ["repo:"])
        #expect(addedView.filter.lastDays == 14)
        #expect(addedView.groupByLabelPrefix == "repo:")

        // Move "Repo reviews" up twice and down once
        #expect(harness.viewsState.moveView(
            id: addedView.id, offset: -1, in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, store: harness.wrappedStore
        ))
        #expect(harness.viewsState.moveView(
            id: addedView.id, offset: -1, in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, store: harness.wrappedStore
        ))
        #expect(try fixture.work().blocks?.views?.map(\.id) == ["main", "slackDori", addedView.id, "working", "done"])
        #expect(harness.viewsState.moveView(
            id: addedView.id, offset: 1, in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, store: harness.wrappedStore
        ))
        #expect(try fixture.work().blocks?.views?.map(\.id) == ["main", "slackDori", "working", addedView.id, "done"])

        // Removing custom status leaves threads using that status visible under their built-in status
        let now = Date()
        let thread = DockThread(
            id: "t1", title: "PR #1", status: .working, createdAt: now, updatedAt: now,
            placement: .main, source: .github, customStatus: addedStatus.id, labels: ["repo:sleepycroc/dori-dock"]
        )
        let workingView = try #require(try fixture.work().blocks?.views?.first { $0.id == "working" })
        // Before status removal, effectiveStatus is custom:<id>, so it does NOT match builtin "working"-only view
        #expect(try fixture.work().blocks?.threads(in: workingView, threads: [thread], now: now).first?.threads.isEmpty == true)

        #expect(harness.statusesState.removeStatus(
            id: addedStatus.id,
            in: &harness.form,
            baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        #expect(try fixture.work().blocks?.statuses.isEmpty == true)
        // After removal, thread falls back to builtin .working and matches "In progress"
        #expect(try fixture.work().blocks?.threads(in: workingView, threads: [thread], now: now).first?.threads.map(\.id) == ["t1"])
    }

    @Test func githubConnectMismatchAndDisconnectNeverRenderTheToken() async throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }
        let token = "ghp_uifixture0123456789abcdef"
        let credentials = fixture.paths.profileDirectory("work").appendingPathComponent("github/credentials.json")
        let account = GitHubAccount(
            paths: fixture.paths, profileId: "work", locations: ProfileLocations(homeDirectory: fixture.root.path)
        )
        func renderedTokenFree(_ view: NSView) -> Bool {
            !OffscreenSettingsHost.renderedStrings(in: view).contains { $0.contains(token) }
        }

        let settingsBefore = try Data(contentsOf: fixture.paths.settingsFile)
        let mismatch = GitHubConnectionModel(account: account, login: nil, transport: GitHubUserFixture(login: "samsung-ops"))
        let mismatchHost = OffscreenSettingsHost.render(HostedGitHubFormView(connection: mismatch), width: 560, height: 420)
        defer { OffscreenSettingsHost.close(mismatchHost) }
        mismatch.expectedLogin = "sleepycroc"
        mismatch.token = token
        await mismatch.connect()
        OffscreenSettingsHost.settleLayout(mismatchHost.view, window: mismatchHost.window)
        #expect(OffscreenSettingsHost.renderedStrings(in: mismatchHost.view)
            .contains("GitHub login does not match the expected account."))
        #expect(mismatch.login == nil)
        #expect(try Data(contentsOf: fixture.paths.settingsFile) == settingsBefore)
        #expect(!FileManager.default.fileExists(atPath: credentials.path))
        #expect(renderedTokenFree(mismatchHost.view))

        var savedLogins: [String?] = []
        let connection = GitHubConnectionModel(
            account: account, login: nil, transport: GitHubUserFixture(login: "sleepycroc"),
            onSaved: { savedLogins.append($0.github?.login) }
        )
        let hosted = OffscreenSettingsHost.render(HostedGitHubFormView(connection: connection), width: 560, height: 420)
        defer { OffscreenSettingsHost.close(hosted) }
        connection.expectedLogin = "SleepyCroc"
        connection.token = token
        await connection.connect()
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("Connected as sleepycroc"))
        #expect(try fixture.work().github?.login == "sleepycroc")
        #expect(try account.loadToken() == token)
        #expect(!(try String(contentsOf: fixture.paths.settingsFile, encoding: .utf8).contains(token)))
        #expect(renderedTokenFree(hosted.view))

        connection.disconnect()
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        #expect(try fixture.work().github == nil)
        #expect(try account.loadToken() == nil)
        #expect(!OffscreenSettingsHost.renderedStrings(in: hosted.view).contains("Connected as sleepycroc"))
        #expect(connection.showsForm)
        #expect(savedLogins == ["sleepycroc", nil])
        #expect(renderedTokenFree(hosted.view))
    }

    @Test func viewEditSheetKeepsCliFilterChangesSavedWhileItWasOpen() throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }
        let thread = try fixture.newThread()
        func confirmed(_ args: [String]) throws {
            let line = try fixture.runBlock([args[0], "draft"] + args.dropFirst(), thread: thread)
            let draftId = try #require(line.dropFirst(6).split(separator: ":").first.map(String.init))
            try fixture.approve(thread)
            _ = try fixture.runBlock([args[0], "confirm", "--draft", draftId], thread: thread)
        }
        try confirmed(["status", "add", "--name", "Review"])
        let review = try #require(try fixture.work().blocks?.statuses.first)
        try confirmed(["view", "add", "--name", "Repo", "--source", "github", "--source", "slack", "--label", "repo:"])
        let repo = try #require(try fixture.work().blocks?.views?.last)
        #expect(repo.filter.sources == [.github, .slack])

        let harness = HostedBlocksHarness(profile: try fixture.work(), store: fixture.blocksStore)
        let hosted = OffscreenSettingsHost.render(
            HostedViewsAndStatusesFormView(harness: harness), width: 660, height: 1400
        )
        defer { OffscreenSettingsHost.close(hosted) }
        // Six view rows (Move Up, Move Down, Edit, Delete), then Rename and Remove for the one status; Repo is the last view.
        func clickRepoEdit() throws {
            let buttons = OffscreenSettingsHost.actionButtons(in: hosted.view)
            try #require(buttons.count == 6 * 4 + 2)
            buttons[5 * 4 + 2].performClick(nil)
        }
        func pressDone() {
            OffscreenSettingsHost.settleLayout(editor.view, window: editor.window)
            harness.viewsState.commitActiveDraft(
                into: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, store: harness.wrappedStore
            )
        }
        try clickRepoEdit()
        #expect(harness.viewsState.activeDraft?.id == repo.id)
        let editor = OffscreenSettingsHost.render(HostedViewEditorView(harness: harness), width: 520, height: 820)
        defer { OffscreenSettingsHost.close(editor) }
        harness.viewsState.activeDraft?.view.name = "Renamed"

        try confirmed(["view", "edit", "--view", repo.id, "--source", "dock", "--label", "channel:dev"])
        pressDone()
        #expect(harness.viewsState.activeDraft == nil)
        let renamed = try #require(try fixture.work().blocks?.views?.first { $0.id == repo.id })
        #expect(renamed.name == "Renamed")
        #expect(renamed.filter.sources == [.dock])
        #expect(renamed.filter.labels == ["channel:dev"])

        try harness.reload(from: fixture.store)
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        try clickRepoEdit()
        harness.viewsState.activeDraft?.statuses.insert("custom:" + review.id)
        OffscreenSettingsHost.settleLayout(editor.view, window: editor.window)
        #expect(harness.statusesState.removeStatus(
            id: review.id, in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        pressDone()
        #expect(harness.viewsState.activeDraft?.errorMessage == ViewEditorDraft.removedStatusMessage)
        #expect(try fixture.work().blocks?.views?.first { $0.id == repo.id } == renamed)
    }

    @Test func profileSaveKeepsOwnerMentionDisabledByRulesWhileAnotherMentionEditIsPending() throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }
        try fixture.store.update(id: "work") { profile in
            var enabled = profile
            enabled.slack?.ownerMention.enabled = true
            return enabled
        }
        let harness = HostedBlocksHarness(profile: try fixture.work(), store: fixture.blocksStore)
        harness.form.slack?.ownerMention.groups.here = true
        #expect(harness.rulesState.setDefaultRule(
            .owner, enabled: false, in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        #expect(try fixture.work().slack?.ownerMention.enabled == false)

        try SlackProfileEditorState.saveProfile(
            form: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, editing: true, store: fixture.store
        )
        let saved = try #require(try fixture.work().slack?.ownerMention)
        #expect(saved.enabled == false)
        #expect(saved.groups.here == true)
    }

    @Test func unsavedProfileRefusesInMemoryBlockEdits() {
        var form = ProfileForm(nil)
        var baseline = SlackOwnerMention()
        var statuses = StatusesEditorState()
        statuses.newStatusName = "Review"
        #expect(statuses.addStatus(in: &form, baselineOwnerMention: &baseline, store: nil) == nil)
        #expect(statuses.bannerMessage == BlocksProfileStore.saveProfileFirstMessage)
        var views = ViewsEditorState()
        #expect(!views.deleteView(id: "main", in: &form, baselineOwnerMention: &baseline, store: nil))
        var rules = RulesEditorState()
        rules.beginAdding()
        rules.activeDraft?.rule.name = "Unsaved"
        #expect(!rules.commitActiveDraft(into: &form, baselineOwnerMention: &baseline, store: nil))
        #expect(form.blocks == nil)
    }

    @Test func cancelledOrDisconnectedChangeNeverReconnectsWhenGitHubAnswersLate() async throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }
        let account = GitHubAccount(
            paths: fixture.paths, profileId: "work", locations: ProfileLocations(homeDirectory: fixture.root.path)
        )
        let original = "ghp_originaltoken0123456789"
        try await account.connect(token: original, expectedLogin: "sleepycroc", transport: GitHubUserFixture(login: "sleepycroc"))
        let gate = GatedGitHubTransport(login: "octocat")
        var arrivals = gate.arrivals.makeAsyncIterator()
        let connection = GitHubConnectionModel(account: account, login: "sleepycroc", transport: gate)

        connection.beginChange()
        connection.expectedLogin = "octocat"
        connection.token = "ghp_replacement0123456789"
        let cancelled = Task { await connection.connect() }
        _ = await arrivals.next()
        connection.cancelChange()
        #expect(!connection.isConnecting)
        gate.release()
        await cancelled.value
        #expect(try fixture.work().github?.login == "sleepycroc")
        #expect(try account.loadToken() == original)
        #expect(connection.login == "sleepycroc")

        connection.beginChange()
        connection.expectedLogin = "octocat"
        connection.token = "ghp_replacement0123456789"
        let disconnected = Task { await connection.connect() }
        _ = await arrivals.next()
        connection.disconnect()
        gate.release()
        await disconnected.value
        #expect(try fixture.work().github == nil)
        #expect(try account.loadToken() == nil)
        #expect(connection.login == nil)
    }

    @Test(arguments: [false, true])
    func disconnectFromAnotherEditorOrTheCliRetiresAPendingConnect(viaCLI: Bool) async throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }
        let account = GitHubAccount(
            paths: fixture.paths, profileId: "work", locations: ProfileLocations(homeDirectory: fixture.root.path)
        )
        try await account.connect(
            token: "ghp_originaltoken0123456789", expectedLogin: "sleepycroc",
            transport: GitHubUserFixture(login: "sleepycroc")
        )
        let gate = GatedGitHubTransport(login: "octocat")
        var arrivals = gate.arrivals.makeAsyncIterator()
        var dismissed: GitHubConnectionModel? = GitHubConnectionModel(account: account, login: "sleepycroc", transport: gate)
        dismissed?.beginChange()
        dismissed?.expectedLogin = "octocat"
        dismissed?.token = "ghp_replacement0123456789"
        let pending = Task { [dismissed] in await dismissed?.connect() }
        _ = await arrivals.next()
        dismissed = nil

        if viaCLI {
            let result = await DockCLI(paths: fixture.paths).execute(["github", "disconnect", "--dori", "work"])
            #expect(result.exitCode == 0, Comment(rawValue: result.stderr))
        } else {
            let reopened = GitHubConnectionModel(account: account, login: "sleepycroc")
            reopened.disconnect()
            #expect(reopened.login == nil)
        }
        #expect(try fixture.work().github == nil)
        gate.release()
        await pending.value
        #expect(try fixture.work().github == nil)
        #expect(try account.loadToken() == nil)
    }

    @Test func viewFilteredToARemovedStatusCanSwitchToABuiltInStatus() throws {
        let fixture = try BlocksSettingsFixture()
        defer { fixture.remove() }
        let thread = try fixture.newThread()
        func confirmed(_ args: [String]) throws {
            let line = try fixture.runBlock([args[0], "draft"] + args.dropFirst(), thread: thread)
            let draftId = try #require(line.dropFirst(6).split(separator: ":").first.map(String.init))
            try fixture.approve(thread)
            _ = try fixture.runBlock([args[0], "confirm", "--draft", draftId], thread: thread)
        }
        try confirmed(["status", "add", "--name", "Review"])
        let review = try #require(try fixture.work().blocks?.statuses.first)
        try confirmed(["view", "add", "--name", "Reviews", "--status", "custom:" + review.id])
        let reviews = try #require(try fixture.work().blocks?.views?.last)

        let harness = HostedBlocksHarness(profile: try fixture.work(), store: fixture.blocksStore)
        let hosted = OffscreenSettingsHost.render(
            HostedViewsAndStatusesFormView(harness: harness), width: 660, height: 1400
        )
        defer { OffscreenSettingsHost.close(hosted) }
        #expect(harness.statusesState.removeStatus(
            id: review.id, in: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention,
            store: harness.wrappedStore
        ))
        OffscreenSettingsHost.settleLayout(hosted.view, window: hosted.window)
        // Six view rows with Move Up, Move Down, Edit and Delete each; Reviews is the last.
        let buttons = OffscreenSettingsHost.actionButtons(in: hosted.view)
        try #require(buttons.count == 6 * 4)
        buttons[5 * 4 + 2].performClick(nil)
        #expect(harness.viewsState.activeDraft?.id == reviews.id)
        let editor = OffscreenSettingsHost.render(HostedViewEditorView(harness: harness), width: 520, height: 820)
        defer { OffscreenSettingsHost.close(editor) }
        // 2 placements, 3 built-in statuses, 1 removed status, 3 sources.
        #expect(OffscreenSettingsHost.checkboxes(in: editor.view).count == 9)
        func pressDone() {
            OffscreenSettingsHost.settleLayout(editor.view, window: editor.window)
            harness.viewsState.commitActiveDraft(
                into: &harness.form, baselineOwnerMention: &harness.baselineOwnerMention, store: harness.wrappedStore
            )
        }

        harness.viewsState.activeDraft?.statuses.insert("working")
        pressDone()
        #expect(harness.viewsState.activeDraft?.errorMessage == ViewEditorDraft.removedStatusMessage)
        #expect(try fixture.work().blocks?.views?.last?.filter.statuses == ["custom:" + review.id])

        harness.viewsState.activeDraft?.statuses.remove("custom:" + review.id)
        pressDone()
        #expect(harness.viewsState.activeDraft == nil)
        #expect(try fixture.work().blocks?.views?.last?.filter.statuses == ["working"])
    }
}
