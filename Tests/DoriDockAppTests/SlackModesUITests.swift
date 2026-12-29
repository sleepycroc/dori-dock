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
    private static let keepAliveWindow: NSWindow = {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: CGRect(x: -30_000, y: -30_000, width: 1, height: 1),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        return window
    }()

    private struct Hosted<V: View> {
        let window: NSWindow
        let view: NSHostingView<V>
    }

    private func render<V: View>(_ rootView: V, width: CGFloat = 640, height: CGFloat = 560) -> Hosted<V> {
        _ = Self.keepAliveWindow
        let frame = CGRect(x: -30_000, y: -30_000, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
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
        RunLoop.main.run(mode: .default, before: Date())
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
        do {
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
        }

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
        settleLayout(hosted.view, window: hosted.window)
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
        editorState.beginEditing(openedImport, in: form)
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
        editorState.beginEditing(builtIn, in: form)
        #expect(editorState.commitActiveDraft(into: &form) == true)
        #expect(form.slack?.ownerMode == builtIn)

        // Open non-built-in mode in editor, touch nothing, press Done.
        editorState.beginEditing(custom, in: form)
        #expect(editorState.commitActiveDraft(into: &form) == true)
        #expect(form.slack?.modes.first(where: { $0.id == custom.id }) == custom)
        #expect(form.slack == slack)
    }

    @Test func openEditorAcrossFormRefreshPreservesCliDisableRuleChangeAndRemoval() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-modes-r2-sheet-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DockPaths(root: root)
        let store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))

        var sharedMode = SlackMode()
        sharedMode.id = "mode-shared"
        sharedMode.name = "Shared mode"
        sharedMode.situation = .appMention
        sharedMode.when = "Someone mentions the app."
        sharedMode.does = "Original"
        sharedMode.enabled = true

        var removableMode = SlackMode()
        removableMode.id = "mode-removable"
        removableMode.name = "Removable mode"
        removableMode.situation = .directMessage
        removableMode.when = "A teammate sends a DM."
        removableMode.does = "Keep it short."
        removableMode.enabled = true

        var workSlack = SlackSettings(appName: "Godori", ownerName: "Geonhee")
        workSlack.modes = [.ownerDefault, sharedMode, removableMode]
        let workProfile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("work-config.json").path,
            stateDirOverride: root.appendingPathComponent("work-state").path,
            slack: workSlack
        )
        let controlProfile = DoriProfile(
            id: "personal",
            name: "Personal",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("personal-config.json").path,
            stateDirOverride: root.appendingPathComponent("personal-state").path,
            slack: SlackSettings(appName: "DoriPersonal", ownerName: "Geonhee")
        )
        try store.save(DockSettings(profiles: [workProfile, controlProfile]))
        try SlackCredentialStore(paths: paths, profileId: "work").save(kind: .bot, token: "xoxb-fake-token")

        func sendOwner(_ threadId: String? = nil) throws -> String {
            let timestamp = threadId == nil ? Date.distantPast : Date.distantFuture
            let service = try ThreadService(profile: workProfile, paths: paths, now: { timestamp })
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

        // CLI import -> stage enable -> approve -> confirm (enabled=true, imported=true).
        let importThread = try sendOwner()
        let importRes = await cli.execute([
            "slack", "mode", "--dori", "work", "import", "--thread", importThread, "--file", importFile.path,
        ])
        #expect(importRes.exitCode == 0)
        let imported = try JSONDecoder().decode(SlackMode.self, from: Data(importRes.stdout.utf8))

        let enableRes = await cli.execute([
            "slack", "mode", "--dori", "work", "enable", imported.id, "--thread", importThread,
        ])
        #expect(enableRes.exitCode == 64)
        let enableDraftObj = try JSONSerialization.jsonObject(with: Data(enableRes.stdout.utf8)) as? [String: Any]
        let enableDraftID = try #require(enableDraftObj?["id"] as? String)
        _ = try sendOwner(importThread)
        let confirmEnableRes = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", importThread, "--draft", enableDraftID,
        ])
        #expect(confirmEnableRes.exitCode == 0)

        // R1 (B1a): open enabled imported mode in editor, edit ONLY name, CLI disables in second thread,
        // refresh lands BEFORE Done, then Done -> Save.
        let snapshot1 = try #require(store.load().profiles.first { $0.id == "work" })
        let openedImport = try #require(snapshot1.slack?.modes.first { $0.id == imported.id })
        #expect(openedImport.enabled == true)
        #expect(openedImport.imported == true)

        var form1 = ProfileForm(snapshot1)
        var mentionState1 = SlackOwnerMentionEditorState(ownerMention: snapshot1.slack!.ownerMention)
        var baselineMention1 = snapshot1.slack!.ownerMention
        var modesState1 = SlackModesEditorState()
        modesState1.beginEditing(openedImport, in: form1)
        modesState1.activeDraft?.mode.name = "Rename only while open"

        let disableThread = try sendOwner()
        let disableRes = await cli.execute([
            "slack", "mode", "--dori", "work", "disable", imported.id, "--thread", disableThread,
        ])
        #expect(disableRes.exitCode == 64)
        let disableObj = try JSONSerialization.jsonObject(with: Data(disableRes.stdout.utf8)) as? [String: Any]
        let disableDraftID = try #require(disableObj?["id"] as? String)
        _ = try sendOwner(disableThread)
        let confirmDisableRes = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", disableThread, "--draft", disableDraftID,
        ])
        #expect(confirmDisableRes.exitCode == 0)

        let reloadedAfterDisable = try #require(store.load().profiles.first { $0.id == "work" })
        _ = mentionState1.reconcileExternalOwnerMention(saved: reloadedAfterDisable, into: &form1)
        baselineMention1 = mentionState1.baselineOwnerMention

        #expect(modesState1.commitActiveDraft(into: &form1) == true)
        try SlackProfileEditorState.saveProfile(
            form: &form1,
            baselineOwnerMention: &baselineMention1,
            editing: true,
            store: store
        )

        let saved1 = try #require(store.load().profiles.first { $0.id == "work" })
        let savedImport1 = try #require(saved1.slack?.modes.first { $0.id == imported.id })
        #expect(savedImport1.name == "Rename only while open")
        #expect(savedImport1.enabled == false)
        #expect(savedImport1.imported == true)

        let raw1 = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.settingsFile)) as? [String: Any]
        let rawSlack1 = try #require((raw1?["profiles"] as? [[String: Any]])?.first { ($0["id"] as? String) == "work" }?["slack"] as? [String: Any])
        let pending1 = try #require(rawSlack1["pendingModes"] as? [[String: Any]])
        #expect(pending1.contains {
            ($0["activation"] as? Bool) == true
                && (($0["mode"] as? [String: Any])?["id"] as? String) == imported.id
                && ($0["thread"] as? String) == disableThread
        })

        // R3 part 1 (B2 field merge): open `sharedMode` in editor, toggle ONLY Enabled off;
        // CLI updates `does` to "Confirmed rule"; refresh lands BEFORE Done; Done -> Save.
        let snapshot2 = try #require(store.load().profiles.first { $0.id == "work" })
        let openedShared = try #require(snapshot2.slack?.modes.first { $0.id == sharedMode.id })
        var form2 = ProfileForm(snapshot2)
        var mentionState2 = SlackOwnerMentionEditorState(ownerMention: snapshot2.slack!.ownerMention)
        var baselineMention2 = snapshot2.slack!.ownerMention
        var modesState2 = SlackModesEditorState()
        modesState2.beginEditing(openedShared, in: form2)
        modesState2.activeDraft?.mode.enabled = false

        let ruleThread = try sendOwner()
        let ruleDraftRes = await cli.execute([
            "slack", "mode", "--dori", "work", "draft", "--thread", ruleThread,
            "--mode-id", sharedMode.id, "--does", "Confirmed rule",
        ])
        #expect(ruleDraftRes.exitCode == 0)
        let ruleObj = try JSONSerialization.jsonObject(with: Data(ruleDraftRes.stdout.utf8)) as? [String: Any]
        let ruleDraftID = try #require(ruleObj?["id"] as? String)
        _ = try sendOwner(ruleThread)
        let confirmRuleRes = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", ruleThread, "--draft", ruleDraftID,
        ])
        #expect(confirmRuleRes.exitCode == 0)

        let reloadedAfterRule = try #require(store.load().profiles.first { $0.id == "work" })
        _ = mentionState2.reconcileExternalOwnerMention(saved: reloadedAfterRule, into: &form2)
        baselineMention2 = mentionState2.baselineOwnerMention
        #expect(form2.slack?.modes.first { $0.id == sharedMode.id }?.does == "Confirmed rule")

        #expect(modesState2.commitActiveDraft(into: &form2) == true)
        try SlackProfileEditorState.saveProfile(
            form: &form2,
            baselineOwnerMention: &baselineMention2,
            editing: true,
            store: store
        )

        let saved2 = try #require(store.load().profiles.first { $0.id == "work" })
        let savedShared = try #require(saved2.slack?.modes.first { $0.id == sharedMode.id })
        #expect(savedShared.enabled == false)
        #expect(savedShared.does == "Confirmed rule")

        // R3 part 2 (B2 deleted mode): open `removableMode` in editor, rename it;
        // CLI confirms remove; refresh lands BEFORE Done; Done drops the edit with banner and Save keeps it removed.
        let snapshot3 = try #require(store.load().profiles.first { $0.id == "work" })
        let openedRemovable = try #require(snapshot3.slack?.modes.first { $0.id == removableMode.id })
        var form3 = ProfileForm(snapshot3)
        var mentionState3 = SlackOwnerMentionEditorState(ownerMention: snapshot3.slack!.ownerMention)
        var baselineMention3 = snapshot3.slack!.ownerMention
        var modesState3 = SlackModesEditorState()
        modesState3.beginEditing(openedRemovable, in: form3)
        modesState3.activeDraft?.mode.name = "Renamed while being deleted"

        let removeThread = try sendOwner()
        let removeDraftRes = await cli.execute([
            "slack", "mode", "--dori", "work", "remove", removableMode.id, "--thread", removeThread,
        ])
        #expect(removeDraftRes.exitCode == 64)
        let removeObj = try JSONSerialization.jsonObject(with: Data(removeDraftRes.stdout.utf8)) as? [String: Any]
        let removeDraftID = try #require(removeObj?["id"] as? String)
        _ = try sendOwner(removeThread)
        let confirmRemoveRes = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", removeThread, "--draft", removeDraftID,
        ])
        #expect(confirmRemoveRes.exitCode == 0)

        let reloadedAfterRemove = try #require(store.load().profiles.first { $0.id == "work" })
        _ = mentionState3.reconcileExternalOwnerMention(saved: reloadedAfterRemove, into: &form3)
        baselineMention3 = mentionState3.baselineOwnerMention
        #expect(form3.slack?.modes.contains { $0.id == removableMode.id } == false)

        _ = modesState3.commitActiveDraft(into: &form3)
        #expect(modesState3.activeDraft == nil)
        #expect(modesState3.bannerMessage == "This mode was removed. Your changes were not saved.")
        #expect(form3.slack?.modes.contains { $0.id == removableMode.id } == false)

        try SlackProfileEditorState.saveProfile(
            form: &form3,
            baselineOwnerMention: &baselineMention3,
            editing: true,
            store: store
        )

        let saved3 = try #require(store.load().profiles.first { $0.id == "work" })
        #expect(saved3.slack?.modes.contains { $0.id == removableMode.id } == false)
        #expect(try store.load().profiles.first { $0.id == "personal" } == controlProfile)
    }

    @Test func localImportActivationConsumesOnlySeenActivationRecordAndNeverNewerReplacement() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-modes-r2-act-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DockPaths(root: root)
        let store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))

        let workProfile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("work-config.json").path,
            stateDirOverride: root.appendingPathComponent("work-state").path,
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        let controlProfile = DoriProfile(
            id: "personal",
            name: "Personal",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("personal-config.json").path,
            stateDirOverride: root.appendingPathComponent("personal-state").path,
            slack: SlackSettings(appName: "DoriPersonal", ownerName: "Geonhee")
        )
        try store.save(DockSettings(profiles: [workProfile, controlProfile]))
        try SlackCredentialStore(paths: paths, profileId: "work").save(kind: .bot, token: "xoxb-fake-token")

        func sendOwner(_ threadId: String? = nil) throws -> String {
            let timestamp = threadId == nil ? Date.distantPast : Date.distantFuture
            let service = try ThreadService(profile: workProfile, paths: paths, now: { timestamp })
            return try service.send(
                text: threadId == nil ? "Start thread" : "Approved",
                source: .text,
                threadId: threadId
            )
        }

        func readActivationRecord(for modeID: String) throws -> (id: String, thread: String)? {
            let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.settingsFile)) as? [String: Any]
            let profiles = raw?["profiles"] as? [[String: Any]]
            let slack = profiles?.first { ($0["id"] as? String) == "work" }?["slack"] as? [String: Any]
            let pending = slack?["pendingModes"] as? [[String: Any]] ?? []
            guard let match = pending.first(where: {
                ($0["activation"] as? Bool) == true
                    && (($0["mode"] as? [String: Any])?["id"] as? String) == modeID
            }),
            let id = match["id"] as? String,
            let thread = match["thread"] as? String else {
                return nil
            }
            return (id, thread)
        }

        let cli = DockCLI(paths: paths)
        let importFile = root.appendingPathComponent("imported.json")
        let template = try #require(SlackMode.templates.first { $0.id == "notify-only" })
        try template.exported().write(to: importFile)

        // Control case: CLI import creates activation A; Settings turns it on and saves while A is still current -> consumes A.
        let controlImportThread = try sendOwner()
        let controlImportRes = await cli.execute([
            "slack", "mode", "--dori", "work", "import", "--thread", controlImportThread, "--file", importFile.path,
        ])
        #expect(controlImportRes.exitCode == 0)
        let controlImported = try JSONDecoder().decode(SlackMode.self, from: Data(controlImportRes.stdout.utf8))
        let controlRecordA = try #require(try readActivationRecord(for: controlImported.id))
        #expect(controlRecordA.thread == controlImportThread)

        let controlSnapshot = try #require(store.load().profiles.first { $0.id == "work" })
        var controlForm = ProfileForm(controlSnapshot)
        var controlBaselineMention = controlSnapshot.slack!.ownerMention
        var controlEditor = SlackModesEditorState()
        controlEditor.setModeEnabled(true, id: controlImported.id, in: &controlForm)
        // A refresh before Save must not forget the activation; A is still on disk until Save.
        controlForm.reconcileModes(with: try #require(controlSnapshot.slack))
        try SlackProfileEditorState.saveProfile(
            form: &controlForm,
            baselineOwnerMention: &controlBaselineMention,
            editing: true,
            store: store
        )

        let afterControlSave = try #require(store.load().profiles.first { $0.id == "work" })
        let savedControlMode = try #require(afterControlSave.slack?.modes.first { $0.id == controlImported.id })
        #expect(savedControlMode.enabled == true)
        #expect(savedControlMode.imported == false)
        #expect(try readActivationRecord(for: controlImported.id) == nil)

        // R2 (B1b): CLI import creates activation A. Open Settings and turn it on WITHOUT saving.
        let threadA = try sendOwner()
        let importRes = await cli.execute([
            "slack", "mode", "--dori", "work", "import", "--thread", threadA, "--file", importFile.path,
        ])
        #expect(importRes.exitCode == 0)
        let imported = try JSONDecoder().decode(SlackMode.self, from: Data(importRes.stdout.utf8))
        let recordA = try #require(try readActivationRecord(for: imported.id))
        #expect(recordA.thread == threadA)

        let staleSnapshot = try #require(store.load().profiles.first { $0.id == "work" })
        var staleForm = ProfileForm(staleSnapshot)
        var staleBaselineMention = staleSnapshot.slack!.ownerMention
        var staleEditor = SlackModesEditorState()
        staleEditor.setModeEnabled(true, id: imported.id, in: &staleForm)

        // CLI confirms enable against A in threadA, then confirms disable in threadB, creating replacement activation B.
        let cliEnableRes = await cli.execute([
            "slack", "mode", "--dori", "work", "enable", imported.id, "--thread", threadA,
        ])
        #expect(cliEnableRes.exitCode == 64)
        let cliEnableObj = try JSONSerialization.jsonObject(with: Data(cliEnableRes.stdout.utf8)) as? [String: Any]
        let cliEnableDraftID = try #require(cliEnableObj?["id"] as? String)
        _ = try sendOwner(threadA)
        let cliEnableConfirm = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", threadA, "--draft", cliEnableDraftID,
        ])
        #expect(cliEnableConfirm.exitCode == 0)
        #expect(try readActivationRecord(for: imported.id) == nil)

        let threadB = try sendOwner()
        #expect(threadB != threadA)
        let cliDisableRes = await cli.execute([
            "slack", "mode", "--dori", "work", "disable", imported.id, "--thread", threadB,
        ])
        #expect(cliDisableRes.exitCode == 64)
        let cliDisableObj = try JSONSerialization.jsonObject(with: Data(cliDisableRes.stdout.utf8)) as? [String: Any]
        let cliDisableDraftID = try #require(cliDisableObj?["id"] as? String)
        _ = try sendOwner(threadB)
        let cliDisableConfirm = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", threadB, "--draft", cliDisableDraftID,
        ])
        #expect(cliDisableConfirm.exitCode == 0)

        let recordB = try #require(try readActivationRecord(for: imported.id))
        #expect(recordB.id != recordA.id)
        #expect(recordB.thread == threadB)

        // Save the stale form without intervening refresh: later CLI disable and record B MUST survive.
        try SlackProfileEditorState.saveProfile(
            form: &staleForm,
            baselineOwnerMention: &staleBaselineMention,
            editing: true,
            store: store
        )

        let afterStaleSave = try #require(store.load().profiles.first { $0.id == "work" })
        let savedMode = try #require(afterStaleSave.slack?.modes.first { $0.id == imported.id })
        #expect(savedMode.enabled == false)
        #expect(savedMode.imported == true)
        let survivingRecord = try #require(try readActivationRecord(for: imported.id))
        #expect(survivingRecord.id == recordB.id)
        #expect(survivingRecord.thread == threadB)
        #expect(try store.load().profiles.first { $0.id == "personal" } == controlProfile)
    }

    enum ReactivationPath: CaseIterable { case row, editor, editorOpenAcrossRefresh, rowWithSeenRecordStillCurrent }

    @Test(arguments: ReactivationPath.allCases)
    func importToggledOnOffAcrossRefreshThenOnCannotOverrideNewerCliDisable(_ path: ReactivationPath) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-modes-r3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DockPaths(root: root)
        let store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))
        let workProfile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("work-config.json").path,
            stateDirOverride: root.appendingPathComponent("work-state").path,
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        try store.save(DockSettings(profiles: [workProfile]))
        try SlackCredentialStore(paths: paths, profileId: "work").save(kind: .bot, token: "xoxb-fake-token")

        func sendOwner(_ threadId: String? = nil) throws -> String {
            let timestamp = threadId == nil ? Date.distantPast : Date.distantFuture
            let service = try ThreadService(profile: workProfile, paths: paths, now: { timestamp })
            return try service.send(text: threadId == nil ? "Start thread" : "Approved", source: .text, threadId: threadId)
        }
        func loadWork() throws -> DoriProfile { try #require(store.load().profiles.first { $0.id == "work" }) }
        func pendingRecords() throws -> [[String: Any]] {
            let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.settingsFile)) as? [String: Any]
            let profiles = raw?["profiles"] as? [[String: Any]]
            let slack = profiles?.first { ($0["id"] as? String) == "work" }?["slack"] as? [String: Any]
            return slack?["pendingModes"] as? [[String: Any]] ?? []
        }
        func activationRecord(for modeID: String) throws -> (id: String, thread: String)? {
            guard let match = try pendingRecords().first(where: {
                ($0["activation"] as? Bool) == true && (($0["mode"] as? [String: Any])?["id"] as? String) == modeID
            }), let id = match["id"] as? String, let thread = match["thread"] as? String else { return nil }
            return (id, thread)
        }
        let cli = DockCLI(paths: paths)
        func stageAndConfirm(_ action: String, _ modeID: String, thread: String) async throws {
            let staged = await cli.execute(["slack", "mode", "--dori", "work", action, modeID, "--thread", thread])
            #expect(staged.exitCode == 64)
            let object = try JSONSerialization.jsonObject(with: Data(staged.stdout.utf8)) as? [String: Any]
            let draftID = try #require(object?["id"] as? String)
            _ = try sendOwner(thread)
            let confirmed = await cli.execute([
                "slack", "mode", "--dori", "work", "confirm", "--thread", thread, "--draft", draftID,
            ])
            #expect(confirmed.exitCode == 0)
        }

        // 1. CLI import from T1 creates activation A; Settings toggles the row on, then off, without saving.
        let importFile = root.appendingPathComponent("imported.json")
        try #require(SlackMode.templates.first { $0.id == "notify-only" }).exported().write(to: importFile)
        let threadA = try sendOwner()
        let importRes = await cli.execute([
            "slack", "mode", "--dori", "work", "import", "--thread", threadA, "--file", importFile.path,
        ])
        #expect(importRes.exitCode == 0)
        let modeID = try JSONDecoder().decode(SlackMode.self, from: Data(importRes.stdout.utf8)).id
        let recordA = try #require(try activationRecord(for: modeID))

        let opened = try loadWork()
        var form = ProfileForm(opened)
        var mentionState = SlackOwnerMentionEditorState(ownerMention: opened.slack!.ownerMention)
        var baselineMention = opened.slack!.ownerMention
        var modesState = SlackModesEditorState()
        modesState.setModeEnabled(true, id: modeID, in: &form)
        modesState.setModeEnabled(false, id: modeID, in: &form)

        // 2. An unrelated CLI document change (an enable staged in T1) reaches the form through a refresh.
        let stagedEnable = await cli.execute(["slack", "mode", "--dori", "work", "enable", modeID, "--thread", threadA])
        #expect(stagedEnable.exitCode == 64)
        let stagedEnableID = try #require(
            (try JSONSerialization.jsonObject(with: Data(stagedEnable.stdout.utf8)) as? [String: Any])?["id"] as? String
        )
        _ = mentionState.reconcileExternalOwnerMention(saved: try loadWork(), into: &form)
        baselineMention = mentionState.baselineOwnerMention
        let refreshed = try #require(form.slack?.modes.first { $0.id == modeID })
        #expect(refreshed.enabled == false)
        #expect(refreshed.imported == true)

        // 3. The owner turns it on again, while the form still shows A.
        switch path {
        case .row, .rowWithSeenRecordStillCurrent:
            modesState.setModeEnabled(true, id: modeID, in: &form)
        case .editor, .editorOpenAcrossRefresh:
            modesState.beginEditing(refreshed, in: form)
            modesState.activeDraft?.mode.enabled = true
            if path == .editor { #expect(modesState.commitActiveDraft(into: &form) == true) }
        }

        if path == .rowWithSeenRecordStillCurrent {
            try SlackProfileEditorState.saveProfile(
                form: &form, baselineOwnerMention: &baselineMention, editing: true, store: store
            )
            let saved = try #require(try loadWork().slack?.modes.first { $0.id == modeID })
            #expect(saved.enabled == true)
            #expect(saved.imported == false)
            #expect(try activationRecord(for: modeID) == nil)
            #expect(try pendingRecords().contains { ($0["id"] as? String) == stagedEnableID })
            return
        }

        // 4. CLI confirms the enable against A in T1, then a disable in T2, creating replacement B.
        _ = try sendOwner(threadA)
        let confirmEnable = await cli.execute([
            "slack", "mode", "--dori", "work", "confirm", "--thread", threadA, "--draft", stagedEnableID,
        ])
        #expect(confirmEnable.exitCode == 0)
        let threadB = try sendOwner()
        try await stageAndConfirm("disable", modeID, thread: threadB)
        let recordB = try #require(try activationRecord(for: modeID))
        #expect(recordB.id != recordA.id)
        #expect(recordB.thread == threadB)

        if path == .editorOpenAcrossRefresh {
            _ = mentionState.reconcileExternalOwnerMention(saved: try loadWork(), into: &form)
            baselineMention = mentionState.baselineOwnerMention
            #expect(modesState.commitActiveDraft(into: &form) == true)
        }

        // 5. Saving the stale form keeps the newer disable, the imported mark and B.
        try SlackProfileEditorState.saveProfile(
            form: &form, baselineOwnerMention: &baselineMention, editing: true, store: store
        )
        let saved = try #require(try loadWork().slack?.modes.first { $0.id == modeID })
        #expect(saved.enabled == false)
        #expect(saved.imported == true)
        let surviving = try #require(try activationRecord(for: modeID))
        #expect(surviving.id == recordB.id)
        #expect(surviving.thread == threadB)
    }

    enum ImportActivationCase: CaseIterable { case probeQRow, probeQEditor, probePRow, probePEditor }

    /// Q: on, unrelated CLI draft + refresh, off, on, Save. P: on, off, CLI enable staged + refresh, on, Save.
    /// Either way the owner's last action enables the import and consumes only its activation record.
    @Test(arguments: ImportActivationCase.allCases)
    func ownerEnableAfterRefreshConsumesCurrentActivationAndKeepsDrafts(_ testCase: ImportActivationCase) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let threadA = try fixture.newThread()
        let modeID = try await fixture.importTemplate(thread: threadA)
        let session = try fixture.openSession()
        let viaEditor = testCase == .probeQEditor || testCase == .probePEditor

        session.setEnabled(true, id: modeID, viaEditor: viaEditor)
        let draftID: String
        switch testCase {
        case .probeQRow, .probeQEditor:
            let unrelated = await fixture.run(
                ["draft", "--mode-id", SlackMode.ownerDefault.id, "--does", "Unrelated"], thread: try fixture.newThread()
            )
            #expect(unrelated.exitCode == 0)
            draftID = try #require(fixture.jsonID(unrelated))
            try session.refresh()
            session.setEnabled(false, id: modeID, viaEditor: viaEditor)
        case .probePRow, .probePEditor:
            session.setEnabled(false, id: modeID, viaEditor: viaEditor)
            let staged = await fixture.run(["enable", modeID], thread: threadA)
            #expect(staged.exitCode == 64)
            draftID = try #require(fixture.jsonID(staged))
            try session.refresh()
        }
        session.setEnabled(true, id: modeID, viaEditor: viaEditor)
        try session.save()

        let saved = try #require(try fixture.work().slack?.modes.first { $0.id == modeID })
        #expect(saved.enabled == true)
        #expect(saved.imported == false)
        #expect(try fixture.activationIDs(for: modeID).isEmpty)
        #expect(try fixture.pendingIDs().contains(draftID))
    }

    @Test func enablingImportConsumesOnlyItsActivationAndDisablingOrOtherSavesConsumeNothing() async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let thread = try fixture.newThread()
        let enabledID = try await fixture.importTemplate(thread: thread)
        let otherID = try await fixture.importTemplate(thread: thread)
        let draft = await fixture.run(["draft", "--mode-id", enabledID, "--does", "Drafted rule"], thread: try fixture.newThread())
        #expect(draft.exitCode == 0)
        let draftID = try #require(fixture.jsonID(draft))
        let otherActivation = try fixture.activationIDs(for: otherID)
        #expect(otherActivation.count == 1)
        #expect(try fixture.activationIDs(for: enabledID).count == 1)

        // I2: enabling one import consumes its activation only; the other import's record and the draft stay.
        let session = try fixture.openSession()
        session.setEnabled(true, id: otherID, viaEditor: false)
        session.setEnabled(false, id: otherID, viaEditor: false)
        session.setEnabled(true, id: enabledID, viaEditor: false)
        try session.save()
        let modes = try #require(try fixture.work().slack?.modes)
        #expect(modes.first { $0.id == enabledID }.map { $0.enabled && !$0.imported } == true)
        #expect(modes.first { $0.id == otherID }.map { !$0.enabled && $0.imported } == true)
        #expect(try fixture.activationIDs(for: enabledID).isEmpty)
        #expect(try fixture.activationIDs(for: otherID) == otherActivation)
        let pendingAfterEnable = try fixture.pendingIDs()
        #expect(pendingAfterEnable.contains(draftID))

        // I3: turning a mode off, or saving any other edit, removes no pending record. Save closes the editor,
        // so each change opens a fresh form.
        let disabling = try fixture.openSession()
        disabling.setEnabled(false, id: enabledID, viaEditor: false)
        try disabling.save()
        let renaming = try fixture.openSession()
        let renamed = try #require(renaming.form.slack?.modes.firstIndex { $0.id == otherID })
        renaming.form.slack?.modes[renamed].name = "Renamed import"
        try renaming.save()
        let savedModes = try #require(try fixture.work().slack?.modes)
        #expect(savedModes.first { $0.id == enabledID }?.enabled == false)
        #expect(savedModes.first { $0.id == otherID }.map {
            $0.name == "Renamed import" && !$0.enabled && $0.imported
        } == true)
        #expect(try fixture.pendingIDs() == pendingAfterEnable)
    }

    enum EditorRefreshCase: CaseIterable {
        case cliDisableThenLocalRename, cliRuleThenLocalToggle, cliRuleThenLocalRule, cliRemovalThenLocalRename
    }

    /// Round 2: a refresh lands while the editor is open; per field, disk wins for what it changed.
    @Test(arguments: EditorRefreshCase.allCases)
    func refreshWhileEditorOpenKeepsDiskChangedFields(_ testCase: EditorRefreshCase) throws {
        var mode = SlackMode()
        mode.id = "mode-shared"
        mode.name = "Shared mode"
        mode.situation = .appMention
        mode.when = "Someone mentions the app."
        mode.does = "Original"
        var initial = SlackSettings(appName: "Godori", ownerName: "Geonhee")
        initial.modes = [.ownerDefault, mode]
        var form = ProfileForm(DoriProfile(id: "work", name: "Work", workingDirectory: "~/work", slack: initial))
        var modesState = SlackModesEditorState()
        modesState.beginEditing(mode, in: form)

        var latest = initial
        switch testCase {
        case .cliDisableThenLocalRename: latest.modes[1].enabled = false
        case .cliRuleThenLocalToggle, .cliRuleThenLocalRule: latest.modes[1].does = "Confirmed rule"
        case .cliRemovalThenLocalRename: latest.modes.removeAll { $0.id == mode.id }
        }
        form.reconcileModes(with: latest)
        switch testCase {
        case .cliDisableThenLocalRename, .cliRemovalThenLocalRename: modesState.activeDraft?.mode.name = "Renamed"
        case .cliRuleThenLocalToggle: modesState.activeDraft?.mode.enabled = false
        case .cliRuleThenLocalRule: modesState.activeDraft?.mode.does = "Stale local rule"
        }
        let committed = modesState.commitActiveDraft(into: &form)
        form.reconcileModes(with: latest)

        let result = form.slack?.modes.first { $0.id == mode.id }
        switch testCase {
        case .cliDisableThenLocalRename:
            #expect(committed)
            #expect(result.map { $0.name == "Renamed" && !$0.enabled } == true)
        case .cliRuleThenLocalToggle:
            #expect(committed)
            #expect(result.map { $0.does == "Confirmed rule" && !$0.enabled } == true)
        case .cliRuleThenLocalRule:
            #expect(committed)
            #expect(result.map { $0.does == "Confirmed rule" && $0.enabled } == true)
        case .cliRemovalThenLocalRename:
            #expect(!committed)
            #expect(result == nil)
            #expect(modesState.bannerMessage == SlackModesEditorState.removedModeBannerMessage)
        }
    }
}

/// A work profile in a temporary dock root, driven by the real CLI and the Settings form state.
@MainActor
private final class ModesCLIFixture {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("dori-dock-modes-intent-\(UUID().uuidString)", isDirectory: true)
    let paths: DockPaths
    let store: SettingsStore
    let profile: DoriProfile
    let cli: DockCLI

    init() throws {
        paths = DockPaths(root: root)
        store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))
        profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("work-config.json").path,
            stateDirOverride: root.appendingPathComponent("work-state").path,
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        cli = DockCLI(paths: paths)
        try store.save(DockSettings(profiles: [profile]))
        try SlackCredentialStore(paths: paths, profileId: "work").save(kind: .bot, token: "xoxb-fake-token")
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func newThread() throws -> String {
        try ThreadService(profile: profile, paths: paths, now: { .distantPast })
            .send(text: "Start thread", source: .text, threadId: nil)
    }

    func run(_ words: [String], thread: String) async -> CLIResult {
        await cli.execute(["slack", "mode", "--dori", "work"] + words + ["--thread", thread])
    }

    func jsonID(_ result: CLIResult) -> String? {
        (try? JSONSerialization.jsonObject(with: Data(result.stdout.utf8)) as? [String: Any])?["id"] as? String
    }

    func importTemplate(thread: String) async throws -> String {
        let file = root.appendingPathComponent("import-\(UUID().uuidString).json")
        try #require(SlackMode.templates.first { $0.id == "notify-only" }).exported().write(to: file)
        let result = await run(["import", "--file", file.path], thread: thread)
        #expect(result.exitCode == 0)
        return try #require(jsonID(result))
    }

    func work() throws -> DoriProfile { try #require(store.load().profiles.first { $0.id == "work" }) }

    private func pending() throws -> [[String: Any]] {
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.settingsFile)) as? [String: Any]
        let profiles = raw?["profiles"] as? [[String: Any]]
        let slack = profiles?.first { ($0["id"] as? String) == "work" }?["slack"] as? [String: Any]
        return slack?["pendingModes"] as? [[String: Any]] ?? []
    }

    func pendingIDs() throws -> [String] { try pending().compactMap { $0["id"] as? String } }

    func activationIDs(for modeID: String) throws -> [String] {
        try pending().filter {
            ($0["activation"] as? Bool) == true && (($0["mode"] as? [String: Any])?["id"] as? String) == modeID
        }.compactMap { $0["id"] as? String }
    }

    func openSession() throws -> Session { try Session(fixture: self) }

    @MainActor
    final class Session {
        let fixture: ModesCLIFixture
        var form: ProfileForm
        var modesState = SlackModesEditorState()
        var mentionState: SlackOwnerMentionEditorState
        var baselineMention: SlackOwnerMention

        init(fixture: ModesCLIFixture) throws {
            self.fixture = fixture
            let opened = try fixture.work()
            form = ProfileForm(opened)
            baselineMention = try #require(opened.slack?.ownerMention)
            mentionState = SlackOwnerMentionEditorState(ownerMention: baselineMention)
        }

        /// Toggles through the row switch, or through Edit, the Enabled switch and Done.
        func setEnabled(_ enabled: Bool, id: String, viaEditor: Bool) {
            guard viaEditor else { return modesState.setModeEnabled(enabled, id: id, in: &form) }
            guard let mode = form.slack?.modes.first(where: { $0.id == id }) else { return }
            modesState.beginEditing(mode, in: form)
            modesState.activeDraft?.mode.enabled = enabled
            let committed = modesState.commitActiveDraft(into: &form)
            #expect(committed)
        }

        func refresh() throws {
            _ = mentionState.reconcileExternalOwnerMention(saved: try fixture.work(), into: &form)
            baselineMention = mentionState.baselineOwnerMention
        }

        func save() throws {
            try SlackProfileEditorState.saveProfile(
                form: &form, baselineOwnerMention: &baselineMention, editing: true, store: fixture.store
            )
        }
    }
}
