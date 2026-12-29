import AppKit
import DoriDockCore
@testable import DoriDockApp
import Foundation
import SwiftUI
import Testing

@MainActor
private final class HostedModesHarness: ObservableObject {
    @Published var form: ProfileForm
    @Published var modesState: SlackModesEditorState
    @Published var ownerMentionState: SlackOwnerMentionEditorState

    init(form: ProfileForm, ownerMentionState: SlackOwnerMentionEditorState? = nil) {
        self.form = form
        self.modesState = SlackModesEditorState()
        self.ownerMentionState = ownerMentionState ?? SlackOwnerMentionEditorState(
            ownerMention: form.slack?.ownerMention ?? SlackOwnerMention()
        )
    }
}

private struct HostedModesFormView: View {
    @ObservedObject var harness: HostedModesHarness
    let panelIO: SlackModesPanelIO

    var body: some View {
        Form {
            SlackModesSection(
                form: $harness.form,
                state: $harness.modesState,
                ownerMentionState: $harness.ownerMentionState,
                panelIO: panelIO,
                presentsModals: false
            )
        }
        .formStyle(.grouped)
    }
}

private struct HostedModeEditorView: View {
    @ObservedObject var harness: HostedModesHarness

    var body: some View {
        if harness.modesState.activeDraft != nil {
            SlackModeEditorSheet(
                draft: Binding(
                    get: { harness.modesState.activeDraft ?? SlackModeEditorDraft(mode: .ownerDefault, isNew: false) },
                    set: { harness.modesState.activeDraft = $0 }
                ),
                mention: harness.form.slack?.ownerMention ?? SlackOwnerMention(),
                ownerMentionState: harness.ownerMentionState,
                onCancel: { harness.modesState.cancelActiveDraft() },
                onDone: { _ = harness.modesState.commitActiveDraft(into: &harness.form) }
            )
        }
    }
}

@MainActor
@Suite(.serialized)
struct SlackModesUITests {
    private struct Hosted<V: View> {
        let window: NSWindow
        let view: NSHostingView<V>
    }

    private func render<V: View>(_ rootView: V, width: CGFloat = 640, height: CGFloat = 560) -> Hosted<V> {
        _ = NSApplication.shared
        let frame = CGRect(x: -30_000, y: -30_000, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.ignoresMouseEvents = true
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        window.contentView = host
        window.orderFrontRegardless()
        settleLayout(host, window: window)
        return Hosted(window: window, view: host)
    }

    private func close<V>(_ hosted: Hosted<V>) {
        hosted.window.orderOut(nil)
        hosted.window.contentView = nil
    }

    private func settleLayout(_ view: NSView, window: NSWindow, passes: Int = 8) {
        for _ in 0..<passes {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date())
            view.layoutSubtreeIfNeeded()
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func renderedStrings(in view: NSView) -> Set<String> {
        var values = Set<String>()
        for subview in descendants(of: view) where !subview.isHiddenOrHasHiddenAncestor {
            if let field = subview as? NSTextField, !field.stringValue.isEmpty {
                values.insert(field.stringValue)
            }
            if let textView = subview as? NSTextView, !textView.string.isEmpty {
                values.insert(textView.string)
            }
            if let button = subview as? NSButton, !button.title.isEmpty {
                values.insert(button.title)
            }
        }
        return values
    }

    private func nsButtons(in view: NSView) -> [NSButton] {
        descendants(of: view).compactMap { candidate in
            guard let button = candidate as? NSButton, !button.isHiddenOrHasHiddenAncestor else { return nil }
            return button
        }
    }

    private func popupButtons(in view: NSView) -> [NSPopUpButton] {
        nsButtons(in: view).compactMap { $0 as? NSPopUpButton }
    }

    private func actionButtons(in view: NSView) -> [NSButton] {
        nsButtons(in: view).filter { button in
            !(button is NSPopUpButton)
        }
    }

    private func switches(in view: NSView) -> [NSSwitch] {
        descendants(of: view).compactMap { candidate in
            guard let control = candidate as? NSSwitch, !control.isHiddenOrHasHiddenAncestor else { return nil }
            return control
        }
    }

    @Test func modesListRendersBuiltInModeWithMigratedLegacyValuesAndNoDeleteButton() throws {
        let legacyJSON = """
        {
          "appName": "Godori",
          "ownerName": "Geonhee",
          "ownerMention": {
            "enabled": true,
            "ownerUserId": "UOWNER",
            "channels": { "selected": { "_0": ["C01DEV"] } },
            "replyMode": "answerAndNotify",
            "channelReplyModes": { "C01DEV": "notifyOnly" },
            "lookup": "knownContext",
            "handoff": "firstDraft",
            "draftNeedsOwnerOK": false,
            "stayOutWhenOwnerReplied": false,
            "answerOnceWhenBothMentioned": false,
            "rules": "Share only confirmed release dates."
          }
        }
        """
        let migratedSlack = try JSONDecoder().decode(SlackSettings.self, from: Data(legacyJSON.utf8))
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~/work", slack: migratedSlack)
        let harness = HostedModesHarness(form: ProfileForm(profile))

        let builtIn = harness.form.slack!.ownerMode
        #expect(builtIn.id == "owner-mention-default")
        #expect(builtIn.name == "Owner mention default")
        #expect(builtIn.builtIn == true)
        #expect(builtIn.enabled == true)
        #expect(builtIn.replyMode == .answerAndNotify)
        #expect(builtIn.channelReplyModes == ["C01DEV": .notifyOnly])
        #expect(builtIn.lookup == .knownContext)
        #expect(builtIn.handoff == .firstDraft)
        #expect(builtIn.draftNeedsOwnerOK == false)
        #expect(builtIn.stayOutWhenOwnerReplied == false)
        #expect(builtIn.answerOnceWhenBothMentioned == false)
        #expect(builtIn.does == "Share only confirmed release dates.")

        let inertIO = SlackModesPanelIO(
            chooseImportData: { nil },
            saveExportData: { _, _ in false }
        )
        let hosted = render(HostedModesFormView(harness: harness, panelIO: inertIO))
        defer { close(hosted) }

        let labels = renderedStrings(in: hosted.view)
        #expect(labels.contains("Owner mention default"))
        #expect(labels.contains("Built-in"))
        #expect(labels.contains("Owner mention"))
        #expect(!labels.contains("Imported"))

        // Built-in mode row has Edit… and Export…, plus toolbar Import… (3 non-menu action buttons, no Delete…)
        let initialButtons = actionButtons(in: hosted.view)
        #expect(initialButtons.count == 3)
        #expect(popupButtons(in: hosted.view).map(\.title) == ["Add mode"])

        // Attempting delete on built-in is refused in state as well.
        harness.modesState.requestDelete(builtIn)
        #expect(harness.modesState.pendingDeleteMode == nil)
        #expect(harness.modesState.deleteMode(id: builtIn.id, from: &harness.form) == false)
        #expect(harness.form.slack?.modes.count == 1)

        // Clicking the first row action button (Edit…) opens the built-in editor with migrated values.
        initialButtons[0].performClick(nil)
        #expect(harness.modesState.activeDraft?.mode.id == "owner-mention-default")
        let hostedEditor = render(HostedModeEditorView(harness: harness), width: 540, height: 740)
        defer { close(hostedEditor) }

        let editorTexts = renderedStrings(in: hostedEditor.view)
        #expect(editorTexts.contains("Owner mention default"))
        #expect(editorTexts.contains("Share only confirmed release dates."))
        #expect(editorTexts.contains("C01DEV"))
        #expect(editorTexts.contains("Answer and notify me"))
        #expect(editorTexts.contains("Use what Dori already knows"))
        #expect(editorTexts.contains("Prepare a first draft"))
        // Enabled + Start drafts only after my OK + Stay out + Answer once = 4 switches, all reflecting migrated values
        let editorSwitches = switches(in: hostedEditor.view)
        #expect(editorSwitches.count == 4)
        #expect(editorSwitches.filter { $0.state == .on }.count == 1)
        #expect(editorSwitches.filter { $0.state == .off }.count == 3)
    }

    @Test func templateAddBlankAddEditToggleAndDeleteUpdateHostedModesList() throws {
        var profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: "~/work",
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        profile.slack?.ownerMention.channels = .selected(["C01DEV"])
        let harness = HostedModesHarness(form: ProfileForm(profile))
        let inertIO = SlackModesPanelIO(chooseImportData: { nil }, saveExportData: { _, _ in false })

        let hosted = render(HostedModesFormView(harness: harness, panelIO: inertIO), width: 640, height: 640)
        defer { close(hosted) }

        // Add from template
        let answerTemplate = try #require(SlackMode.templates.first { $0.id == "answer-directly" })
        let added = try #require(harness.modesState.addFromTemplate(answerTemplate, into: &harness.form))
        settleLayout(hosted.view, window: hosted.window)

        #expect(added.id != answerTemplate.id)
        #expect(added.name == "Answer directly")
        #expect(added.enabled == true)
        #expect(added.builtIn == false)
        #expect(added.imported == false)
        #expect(added.replyMode == .answerAndNotify)
        #expect(added.lookup == .lookUp)
        #expect(added.handoff == nil)

        var labels = renderedStrings(in: hosted.view)
        #expect(labels.contains("Answer directly"))
        // Built-in row (Edit, Export = 2) + non-built-in row (Edit, Export, Delete = 3) + toolbar (Import = 1) = 6
        #expect(actionButtons(in: hosted.view).count == 6)

        // Toggle the added mode off and back on
        let modeSwitches = switches(in: hosted.view)
        #expect(modeSwitches.count == 2)
        harness.modesState.setModeEnabled(false, id: added.id, in: &harness.form)
        settleLayout(hosted.view, window: hosted.window)
        #expect(harness.form.slack?.modes.first(where: { $0.id == added.id })?.enabled == false)

        harness.modesState.setModeEnabled(true, id: added.id, in: &harness.form)
        settleLayout(hosted.view, window: hosted.window)
        #expect(harness.form.slack?.modes.first(where: { $0.id == added.id })?.enabled == true)

        // Add a blank mode, verify optional "Not set" knobs remain nil unless chosen, and validate inline errors
        harness.modesState.beginAddingBlank()
        let hostedEditor = render(HostedModeEditorView(harness: harness), width: 540, height: 740)
        defer { close(hostedEditor) }

        harness.modesState.activeDraft?.mode.name = "   "
        settleLayout(hostedEditor.view, window: hostedEditor.window)
        #expect(harness.modesState.commitActiveDraft(into: &harness.form) == false)
        let expectedError = try #require(harness.modesState.activeDraft?.errorMessage)
        #expect(!expectedError.isEmpty)
        settleLayout(hostedEditor.view, window: hostedEditor.window)
        let blankNameTexts = renderedStrings(in: hostedEditor.view)
        #expect(blankNameTexts.contains("Enter a mode name."))
        #expect(blankNameTexts.contains(expectedError))

        harness.modesState.activeDraft?.mode.name = "DM triage"
        harness.modesState.activeDraft?.mode.situation = .directMessage
        harness.modesState.activeDraft?.mode.when = "A teammate sends a direct message."
        harness.modesState.activeDraft?.mode.does = "Check context and summarize."
        harness.modesState.activeDraft?.channelsText = "invalid-channel"
        #expect(harness.modesState.activeDraft?.channelsValidationError == SettingsValidationError.invalidSlackChannel.description)
        #expect(harness.modesState.commitActiveDraft(into: &harness.form) == false)

        harness.modesState.activeDraft?.channelsText = "C01DEV, G02OPS"
        harness.modesState.activeDraft?.channelOverridesText = "C01DEV=notify"
        harness.modesState.activeDraft?.mode.handoff = .firstAnalysis
        #expect(harness.modesState.commitActiveDraft(into: &harness.form) == true)
        #expect(harness.modesState.activeDraft == nil)

        settleLayout(hosted.view, window: hosted.window)
        labels = renderedStrings(in: hosted.view)
        #expect(labels.contains("DM triage"))
        #expect(labels.contains("Direct message"))

        let dmMode = try #require(harness.form.slack?.modes.first(where: { $0.name == "DM triage" }))
        #expect(dmMode.channels == ["C01DEV", "G02OPS"])
        #expect(dmMode.channelReplyModes == ["C01DEV": .notifyOnly])
        #expect(dmMode.handoff == .firstAnalysis)
        #expect(dmMode.replyMode == nil)
        #expect(dmMode.lookup == nil)
        #expect(dmMode.draftNeedsOwnerOK == nil)
        #expect(dmMode.stayOutWhenOwnerReplied == nil)
        #expect(dmMode.answerOnceWhenBothMentioned == nil)

        // Delete with confirmation removes non-built-in mode (added row's Delete… button is index 4: [0,1] built-in, [2,3,4] added)
        let currentButtons = actionButtons(in: hosted.view)
        #expect(currentButtons.count == 9) // 2 (built-in) + 3 (added) + 3 (DM triage) + 1 (Import)
        currentButtons[4].performClick(nil)
        let pendingDelete = try #require(harness.modesState.pendingDeleteMode)
        #expect(pendingDelete.id == added.id)
        #expect(harness.modesState.confirmDelete(from: &harness.form) == true)
        #expect(harness.form.slack?.modes.contains(where: { $0.id == added.id }) == false)
    }

    @Test func importStartsDisabledWithImportedBadgeAndNoteUntilTurnedOnAndExportUsesInjectedPanel() throws {
        let profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: "~/work",
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        let harness = HostedModesHarness(form: ProfileForm(profile))

        var sourceMode = SlackMode()
        sourceMode.name = "Release Freeze"
        sourceMode.situation = .appMention
        sourceMode.when = "Someone asks to deploy during freeze."
        sourceMode.does = "Remind them about the freeze and notify the owner."
        sourceMode.channels = ["C01REL"]
        sourceMode.replyMode = .notifyOnly
        let exportedSourceData = try sourceMode.exported()

        @MainActor final class MockPanelBox {
            var nextImportPayload: Data?
            var capturedExportData: Data?
            var capturedExportFilename: String?

            init(_ initial: Data?) {
                nextImportPayload = initial
            }
        }
        let panelBox = MockPanelBox(exportedSourceData)

        let mockIO = SlackModesPanelIO(
            chooseImportData: { panelBox.nextImportPayload },
            saveExportData: { data, filename in
                panelBox.capturedExportData = data
                panelBox.capturedExportFilename = filename
                return true
            }
        )

        let hosted = render(HostedModesFormView(harness: harness, panelIO: mockIO), width: 660, height: 600)
        defer { close(hosted) }

        // Trigger Import… button (the last action button in toolbar) in hosted view (uses injected closure, never opens NSOpenPanel)
        let importButton = try #require(actionButtons(in: hosted.view).last)
        importButton.performClick(nil)
        settleLayout(hosted.view, window: hosted.window)

        let imported = try #require(harness.form.slack?.modes.first(where: { $0.name == "Release Freeze" }))
        #expect(imported.enabled == false)
        #expect(imported.imported == true)
        #expect(imported.builtIn == false)
        #expect(imported.channels == ["C01REL"])
        #expect(imported.replyMode == .notifyOnly)

        var labels = renderedStrings(in: hosted.view)
        #expect(labels.contains("Release Freeze"))
        #expect(labels.contains("Imported"))
        #expect(labels.contains(SlackModesEditorState.importedConfirmationNote))

        // Turning the imported mode on in Settings confirms it: enables it and clears `imported`
        harness.modesState.setModeEnabled(true, id: imported.id, in: &harness.form)
        settleLayout(hosted.view, window: hosted.window)

        let confirmed = try #require(harness.form.slack?.modes.first(where: { $0.id == imported.id }))
        #expect(confirmed.enabled == true)
        #expect(confirmed.imported == false)

        labels = renderedStrings(in: hosted.view)
        #expect(!labels.contains(SlackModesEditorState.importedConfirmationNote))
        #expect(!labels.contains("Imported"))

        // Export uses injected save closure and writes valid portable mode JSON
        #expect(harness.modesState.exportMode(confirmed, using: mockIO) == true)
        #expect(panelBox.capturedExportFilename == "release-freeze.json")
        let exportedData = try #require(panelBox.capturedExportData)
        let reimported = try SlackMode.imported(from: exportedData)
        #expect(reimported.name == "Release Freeze")
        #expect(reimported.enabled == false)
        #expect(reimported.imported == true)

        // Invalid JSON import surfaces validation error inline without altering existing modes
        let countBeforeBadImport = harness.form.slack!.modes.count
        panelBox.nextImportPayload = Data("{\"doriDockMode\":99}".utf8)
        let importButtonAfter = try #require(actionButtons(in: hosted.view).last)
        importButtonAfter.performClick(nil)
        settleLayout(hosted.view, window: hosted.window)

        #expect(harness.form.slack?.modes.count == countBeforeBadImport)
        #expect(harness.modesState.bannerIsError == true)
        #expect(renderedStrings(in: hosted.view).contains(SettingsValidationError.invalidSlackMode.description))
    }

    @Test func renamingImportedModeDoesNotReEnableCliDisabledModeOrConsumePendingRecords() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-modes-b1-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DockPaths(root: root)
        let store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))

        var profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("config.json").path,
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        var extraMode = SlackMode()
        extraMode.id = "mode-pending-delete"
        extraMode.name = "Delete candidate"
        extraMode.situation = .appMention
        extraMode.when = "Someone mentions the app."
        extraMode.does = "Original rule."
        profile.slack?.modes.append(extraMode)
        try store.save(DockSettings(profiles: [profile]))
        try SlackCredentialStore(paths: paths, profileId: "work").save(kind: .bot, token: "xoxb-fake-token")

        func sendOwner(_ threadId: String? = nil) throws -> String {
            let timestamp = threadId == nil ? Date.distantPast : Date.distantFuture
            let service = try ThreadService(profile: profile, paths: paths, now: { timestamp })
            return try service.send(
                text: threadId == nil ? "Start thread" : "Approved",
                source: .text,
                threadId: threadId
            )
        }

        let cli = DockCLI(paths: paths)
        let importFile = root.appendingPathComponent("imported.json")
        let template = try #require(SlackMode.templates.first { $0.id == "notify-only" })
        try template.exported().write(to: importFile)

        // 1. CLI import -> stage enable -> newer owner message -> confirm (stores enabled=true, imported=true).
        let importThread = try sendOwner()
        let importRes = await cli.execute([
            "slack", "mode", "--dori", "work", "import", "--thread", importThread, "--file", importFile.path,
        ])
        #expect(importRes.exitCode == 0)
        let imported = try JSONDecoder().decode(SlackMode.self, from: Data(importRes.stdout.utf8))

        let enableDraftRes = await cli.execute([
            "slack", "mode", "--dori", "work", "enable", imported.id, "--thread", importThread,
        ])
        #expect(enableDraftRes.exitCode == 64)
        let enableDraftObj = try JSONSerialization.jsonObject(with: Data(enableDraftRes.stdout.utf8)) as? [String: Any]
        let enableDraftID = try #require(enableDraftObj?["id"] as? String)
        _ = try sendOwner(importThread)
        let enableConfirmRes = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", importThread, "--draft", enableDraftID,
        ])
        #expect(enableConfirmRes.exitCode == 0)

        let openedProfile = try #require(store.load().profiles.first)
        let openedImport = try #require(openedProfile.slack?.modes.first(where: { $0.id == imported.id }))
        #expect(openedImport.enabled == true)
        #expect(openedImport.imported == true)

        // 2. Open Settings on that saved snapshot: rename the imported mode only, and stage a local delete on extraMode.
        var form = ProfileForm(openedProfile)
        var baselineMention = openedProfile.slack!.ownerMention
        var editorState = SlackModesEditorState()
        editorState.beginEditing(openedImport)
        editorState.activeDraft?.mode.name = "Renamed in Settings"
        #expect(editorState.commitActiveDraft(into: &form) == true)
        editorState.requestDelete(extraMode)
        #expect(editorState.confirmDelete(from: &form) == true)

        // 3. Before Settings saves, CLI disables the imported mode (creating a pending activation record)
        //    and stages a new draft on `extraMode`.
        let disableThread = try sendOwner()
        let disableDraftRes = await cli.execute([
            "slack", "mode", "--dori", "work", "disable", imported.id, "--thread", disableThread,
        ])
        #expect(disableDraftRes.exitCode == 64)
        let disableObj = try JSONSerialization.jsonObject(with: Data(disableDraftRes.stdout.utf8)) as? [String: Any]
        let disableDraftID = try #require(disableObj?["id"] as? String)
        _ = try sendOwner(disableThread)
        let disableConfirmRes = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", disableThread, "--draft", disableDraftID,
        ])
        #expect(disableConfirmRes.exitCode == 0)

        let draftThread = try sendOwner()
        let newDraftRes = await cli.execute([
            "slack", "mode", "--dori", "work", "draft", "--thread", draftThread,
            "--mode-id", extraMode.id, "--does", "Proposed after local delete",
        ])
        #expect(newDraftRes.exitCode == 0)
        let newDraftObj = try JSONSerialization.jsonObject(with: Data(newDraftRes.stdout.utf8)) as? [String: Any]
        let newDraftID = try #require(newDraftObj?["id"] as? String)

        // 4. Save Settings: rename applies, CLI disable & pending activation survive, and the pending draft is not dropped.
        try SlackProfileEditorState.saveProfile(
            form: &form,
            baselineOwnerMention: &baselineMention,
            editing: true,
            store: store
        )

        let afterSave = try #require(store.load().profiles.first)
        let savedImport = try #require(afterSave.slack?.modes.first(where: { $0.id == imported.id }))
        #expect(savedImport.name == "Renamed in Settings")
        #expect(savedImport.enabled == false)
        #expect(savedImport.imported == true)
        #expect(afterSave.slack?.modes.contains(where: { $0.id == extraMode.id }) == false)

        // Verify raw JSON retains both the imported mode's activation record and the pending draft ID.
        let rawSettings = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.settingsFile)) as? [String: Any]
        let profilesJSON = try #require(rawSettings?["profiles"] as? [[String: Any]])
        let slackJSON = try #require(profilesJSON.first?["slack"] as? [String: Any])
        let pendingJSON = try #require(slackJSON["pendingModes"] as? [[String: Any]])
        #expect(pendingJSON.contains {
            ($0["activation"] as? Bool) == true && (($0["mode"] as? [String: Any])?["id"] as? String) == imported.id
        })
        #expect(pendingJSON.contains { ($0["id"] as? String) == newDraftID })
    }

    @Test func openingAndSavingEditorWithoutChangesLeavesBuiltInAndCustomModesEqual() throws {
        var builtIn = SlackMode.ownerDefault
        builtIn.channels = ["C01ONLY"]
        builtIn.replyMode = .answerAndNotify
        builtIn.channelReplyModes = ["C01ONLY": .notifyOnly]
        builtIn.lookup = .knownContext
        builtIn.handoff = .firstDraft
        builtIn.draftNeedsOwnerOK = false
        builtIn.stayOutWhenOwnerReplied = false
        builtIn.answerOnceWhenBothMentioned = false
        builtIn.does = "Custom built-in instructions."

        var custom = SlackMode()
        custom.id = "custom-ops"
        custom.name = "Ops watcher"
        custom.situation = .appMention
        custom.when = "Someone pings the app in ops."
        custom.does = "Check runbook."
        custom.channels = ["C01ONLY", "G02SEC"]
        custom.channelReplyModes = ["C01ONLY": .notifyOnly, "G02SEC": .answerAndNotify]
        custom.replyMode = .answerAndNotify

        var slack = SlackSettings(appName: "Godori", ownerName: "Geonhee")
        slack.ownerMention.channels = .selected(["C01ONLY", "C02OTHER"])
        slack.modes = [builtIn, custom]

        var form = ProfileForm(DoriProfile(id: "work", name: "Work", workingDirectory: "~/work", slack: slack))
        var editorState = SlackModesEditorState()

        // Open built-in mode in editor, touch nothing, press Done.
        editorState.beginEditing(builtIn)
        #expect(editorState.commitActiveDraft(into: &form) == true)
        #expect(form.slack?.ownerMode == builtIn)

        // Open non-built-in mode in editor, touch nothing, press Done.
        editorState.beginEditing(custom)
        #expect(editorState.commitActiveDraft(into: &form) == true)
        #expect(form.slack?.modes.first(where: { $0.id == custom.id }) == custom)
        #expect(form.slack == slack)
    }
}
