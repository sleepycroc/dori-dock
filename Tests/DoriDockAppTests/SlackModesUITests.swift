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
    @Published var defaultModeState: SlackDefaultModeEditorState
    @Published var ownerMentionState: SlackOwnerMentionEditorState

    init(form: ProfileForm, ownerMentionState: SlackOwnerMentionEditorState? = nil) {
        self.form = form
        self.modesState = SlackModesEditorState()
        self.defaultModeState = SlackDefaultModeEditorState(slack: form.slack)
        self.ownerMentionState = ownerMentionState ?? SlackOwnerMentionEditorState(
            ownerMention: form.slack?.ownerMention ?? SlackOwnerMention()
        )
    }
}

private struct HostedModesFormView: View {
    @ObservedObject var harness: HostedModesHarness
    let panelIO: SlackModesPanelIO
    var requiresProfileSave = false

    var body: some View {
        Form {
            SlackModesSection(
                form: $harness.form,
                state: $harness.modesState,
                defaultModeState: $harness.defaultModeState,
                ownerMentionState: $harness.ownerMentionState,
                store: nil,
                requiresProfileSave: requiresProfileSave,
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
                onDone: { _ = harness.modesState.commitActiveDraft(into: &harness.form, store: nil) }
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
        window.animationBehavior = .none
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
        // Ordering windows on or off screen makes AppKit wake and stop the main run loop, which ends the test runner.
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        window.contentView = host
        window.setContentSize(frame.size)
        settleLayout(host, window: window)
        return Hosted(window: window, view: host)
    }

    private func close<V>(_ hosted: Hosted<V>) {
        hosted.window.contentView = nil
        RunLoop.main.run(mode: .default, before: Date())
    }

    private func settleLayout(_ view: NSView, window: NSWindow, passes: Int = 8) {
        for _ in 0..<passes {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(mode: .default, before: Date())
            view.layoutSubtreeIfNeeded()
            for tableView in descendants(of: view).compactMap({ $0 as? NSTableView }) where tableView.numberOfRows > 0 {
                tableView.scrollRowToVisible(0)
            }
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
            let a11yLabel = subview.accessibilityLabel() ?? ""
            if !a11yLabel.isEmpty {
                values.insert(a11yLabel)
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
        let hosted = render(HostedModesFormView(harness: harness, panelIO: inertIO), width: 640, height: 2200)
        defer { close(hosted) }

        let labels = renderedStrings(in: hosted.view)
        #expect(labels.contains("Owner mention default"))
        #expect(labels.contains("Built-in"))
        #expect(labels.contains("Owner mention"))
        #expect(!labels.contains("Imported"))

        // Default mode block includes 3 Add buttons (.buttonStyle(.link)); Built-in mode row has Edit… and Export…, plus toolbar Import… (6 non-menu action buttons, no Delete… for built-in)
        let initialButtons = actionButtons(in: hosted.view)
        #expect(initialButtons.count == 6)
        #expect(popupButtons(in: hosted.view).filter { $0.title == "Add mode" }.count == 1)

        // Attempting delete on built-in is refused in state as well.
        harness.modesState.requestDelete(builtIn)
        #expect(harness.modesState.pendingDeleteMode == nil)
        #expect(harness.modesState.confirmDelete(from: &harness.form, store: nil) == false)
        #expect(harness.form.slack?.modes.count == 1)

        // Clicking the Built-in mode row's Edit… button (index 3 after the 3 Default mode Add buttons) opens the built-in editor with migrated values.
        guard initialButtons.count >= 4 else { return }
        initialButtons[3].performClick(nil)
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

        let hosted = render(HostedModesFormView(harness: harness, panelIO: inertIO), width: 640, height: 2200)
        defer { close(hosted) }

        // Add from template
        let answerTemplate = try #require(SlackMode.templates.first { $0.id == "answer-directly" })
        let added = try #require(harness.modesState.addFromTemplate(answerTemplate, into: &harness.form, store: nil))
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
        // Default mode (3 Add) + Built-in row (Edit, Export = 2) + non-built-in row (Edit, Export, Delete = 3) + toolbar (Import = 1) = 9
        #expect(actionButtons(in: hosted.view).count == 9)

        // Mode row switches share their centerline with that row's buttons; Default mode switches do not.
        let buttonCenters = actionButtons(in: hosted.view).map { $0.convert($0.bounds, to: hosted.view).midY }
        let modeSwitches = switches(in: hosted.view).filter { control in
            let center = control.convert(control.bounds, to: hosted.view).midY
            return buttonCenters.contains { abs($0 - center) < control.bounds.height / 2 }
        }
        #expect(modeSwitches.count == 2)

        // Toggle the added mode off and back on
        harness.modesState.setModeEnabled(false, id: added.id, in: &harness.form, store: nil)
        settleLayout(hosted.view, window: hosted.window)
        #expect(harness.form.slack?.modes.first(where: { $0.id == added.id })?.enabled == false)

        harness.modesState.setModeEnabled(true, id: added.id, in: &harness.form, store: nil)
        settleLayout(hosted.view, window: hosted.window)
        #expect(harness.form.slack?.modes.first(where: { $0.id == added.id })?.enabled == true)

        // Add a blank mode, verify optional "Not set" knobs remain nil unless chosen, and validate inline errors
        harness.modesState.beginAddingBlank()
        do {
            let hostedEditor = render(HostedModeEditorView(harness: harness), width: 540, height: 740)
            defer { close(hostedEditor) }

            harness.modesState.activeDraft?.mode.name = "   "
            settleLayout(hostedEditor.view, window: hostedEditor.window)
            #expect(harness.modesState.commitActiveDraft(into: &harness.form, store: nil) == false)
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
            #expect(harness.modesState.commitActiveDraft(into: &harness.form, store: nil) == false)

            harness.modesState.activeDraft?.channelsText = "C01DEV, G02OPS"
            harness.modesState.activeDraft?.channelOverridesText = "C01DEV=notify"
            harness.modesState.activeDraft?.mode.handoff = .firstAnalysis
            #expect(harness.modesState.commitActiveDraft(into: &harness.form, store: nil) == true)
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

        // Delete with confirmation removes non-built-in mode (added row's Delete… button is index 7: [0,1,2] Default mode Add, [3,4] built-in, [5,6,7] added)
        let currentButtons = actionButtons(in: hosted.view)
        #expect(currentButtons.count == 12)
        guard currentButtons.count >= 8 else { return }
        currentButtons[7].performClick(nil)
        let pendingDelete = try #require(harness.modesState.pendingDeleteMode)
        #expect(pendingDelete.id == added.id)
        #expect(harness.modesState.confirmDelete(from: &harness.form, store: nil) == true)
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

        let hosted = render(HostedModesFormView(harness: harness, panelIO: mockIO), width: 660, height: 2200)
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
        harness.modesState.setModeEnabled(true, id: imported.id, in: &harness.form, store: nil)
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

    enum EditorRaceCase: CaseIterable, Sendable {
        case cliDisableThenOwnerRename, cliRenameThenOwnerRuleEdit, cliRuleThenOwnerToggleOff
        case cliRuleThenOwnerRuleEdit, cliRemovalThenOwnerRename, cliBuiltInRuleThenOwnerBuiltInBehavior
        case cliReplacementActivationThenOwnerEnable
    }

    /// A CLI save lands between opening the editor and Done, with or without a refresh in between. Done writes
    /// only the fields the owner edited onto the latest saved mode.
    @Test(arguments: EditorRaceCase.allCases, [false, true])
    func cliSaveBetweenOpeningEditorAndDoneKeepsOnlyOwnerEditedFields(
        _ testCase: EditorRaceCase, refreshBeforeDone: Bool
    ) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let shared = ModesCLIFixture.sharedModeID
        var importThread = ""
        var target = shared
        if testCase == .cliReplacementActivationThenOwnerEnable {
            importThread = try fixture.newThread()
            target = try await fixture.importTemplate(thread: importThread)
        } else if testCase == .cliBuiltInRuleThenOwnerBuiltInBehavior {
            target = SlackMode.ownerDefault.id
        }
        let session = try fixture.openSession()
        let opened = try #require(try fixture.mode(target))
        try session.openEditor(target)
        let ownerLookup: SlackLookupDepth = opened.lookup == .knownContext ? .lookUp : .knownContext
        switch testCase {
        case .cliDisableThenOwnerRename, .cliRemovalThenOwnerRename: session.modesState.activeDraft?.mode.name = "Owner name"
        case .cliRenameThenOwnerRuleEdit, .cliRuleThenOwnerRuleEdit: session.modesState.activeDraft?.mode.does = "Owner rule"
        case .cliRuleThenOwnerToggleOff: session.modesState.activeDraft?.mode.enabled = false
        case .cliBuiltInRuleThenOwnerBuiltInBehavior: session.modesState.activeDraft?.mode.lookup = ownerLookup
        case .cliReplacementActivationThenOwnerEnable: session.modesState.activeDraft?.mode.enabled = true
        }

        var draftID = ""
        switch testCase {
        case .cliDisableThenOwnerRename: try await fixture.confirm("disable", shared)
        case .cliRenameThenOwnerRuleEdit: try await fixture.confirmDraft(shared, ["--name", "CLI name"])
        case .cliRuleThenOwnerToggleOff, .cliRuleThenOwnerRuleEdit:
            try await fixture.confirmDraft(shared, ["--does", "Confirmed rule"])
        case .cliRemovalThenOwnerRename: try await fixture.confirm("remove", shared)
        case .cliBuiltInRuleThenOwnerBuiltInBehavior:
            try await fixture.confirmDraft(SlackMode.ownerDefault.id, ["--does", "CLI built-in rule"])
        case .cliReplacementActivationThenOwnerEnable:
            let activationA = try fixture.activationIDs(for: target)
            try await fixture.confirm("enable", target, thread: importThread)
            try await fixture.confirm("disable", target)
            let activationB = try fixture.activationIDs(for: target)
            #expect(activationB.count == 1 && activationB != activationA)
            draftID = try await fixture.stageDraft(target, ["--does", "Pending document"])
        }
        if refreshBeforeDone {
            try session.refresh()
            #expect(session.form.slack?.modes == (try fixture.work().slack?.modes))
        }
        let pendingBeforeDone = try fixture.pendingIDs()
        let settingsBeforeDone = try fixture.settingsData()

        let committed = session.done()

        let saved = try fixture.mode(target)
        #expect(session.form.slack?.modes == (try fixture.work().slack?.modes))
        switch testCase {
        case .cliDisableThenOwnerRename:
            #expect(saved.map { $0.name == "Owner name" && !$0.enabled } == true)
        case .cliRenameThenOwnerRuleEdit:
            #expect(saved.map { $0.name == "CLI name" && $0.does == "Owner rule" } == true)
        case .cliRuleThenOwnerToggleOff:
            #expect(saved.map { $0.does == "Confirmed rule" && !$0.enabled } == true)
        case .cliRuleThenOwnerRuleEdit:
            #expect(saved.map { $0.does == "Owner rule" && $0.enabled } == true)
        case .cliRemovalThenOwnerRename:
            #expect(!committed)
            #expect(saved == nil)
            #expect(session.modesState.activeDraft == nil)
            #expect(session.modesState.bannerMessage == SlackModesEditorState.removedModeBannerMessage)
            #expect(try fixture.settingsData() == settingsBeforeDone)
        case .cliBuiltInRuleThenOwnerBuiltInBehavior:
            #expect(saved.map { $0.does == "CLI built-in rule" && $0.lookup == ownerLookup } == true)
        case .cliReplacementActivationThenOwnerEnable:
            #expect(saved.map { $0.enabled && !$0.imported } == true)
            #expect(try fixture.activationIDs(for: target).isEmpty)
            #expect(try fixture.pendingIDs().contains(draftID))
        }
        if testCase == .cliReplacementActivationThenOwnerEnable {
            let consumed = Set(pendingBeforeDone).subtracting(try fixture.pendingIDs())
            #expect(consumed.count == 1)
        } else {
            #expect(committed == (testCase != .cliRemovalThenOwnerRename))
            #expect(try fixture.pendingIDs() == pendingBeforeDone)
        }
    }

    enum ToggleRaceCase: CaseIterable, Sendable {
        case cliRuleThenOwnerOff, cliRenameThenOwnerOff, cliRemovalThenOwnerOff
        case cliReplacementActivationThenOwnerOn, cliEnableThenOwnerOff
    }

    /// A CLI save lands between the last list refresh and a row toggle; the toggle sets only `enabled` on the
    /// latest saved mode.
    @Test(arguments: ToggleRaceCase.allCases)
    func cliSaveBetweenRefreshAndToggleChangesOnlyEnabled(_ testCase: ToggleRaceCase) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let shared = ModesCLIFixture.sharedModeID
        var target = shared
        var importThread = ""
        let importCase = testCase == .cliReplacementActivationThenOwnerOn || testCase == .cliEnableThenOwnerOff
        if importCase {
            importThread = try fixture.newThread()
            target = try await fixture.importTemplate(thread: importThread)
        }
        let session = try fixture.openSession()
        try session.refresh()

        var draftID = ""
        switch testCase {
        case .cliRuleThenOwnerOff: try await fixture.confirmDraft(shared, ["--does", "Confirmed rule"])
        case .cliRenameThenOwnerOff: try await fixture.confirmDraft(shared, ["--name", "CLI name"])
        case .cliRemovalThenOwnerOff: try await fixture.confirm("remove", shared)
        case .cliReplacementActivationThenOwnerOn:
            try await fixture.confirm("enable", target, thread: importThread)
            try await fixture.confirm("disable", target)
            draftID = try await fixture.stageDraft(target, ["--does", "Pending document"])
        case .cliEnableThenOwnerOff:
            try await fixture.confirm("enable", target, thread: importThread)
            draftID = try await fixture.stageDraft(target, ["--does", "Pending document"])
        }
        let pendingBeforeToggle = try fixture.pendingIDs()
        let settingsBeforeToggle = try fixture.settingsData()

        let toggled = session.toggle(testCase == .cliReplacementActivationThenOwnerOn, id: target)

        let saved = try fixture.mode(target)
        #expect(session.form.slack?.modes == (try fixture.work().slack?.modes))
        switch testCase {
        case .cliRuleThenOwnerOff:
            #expect(saved.map { $0.does == "Confirmed rule" && !$0.enabled } == true)
        case .cliRenameThenOwnerOff:
            #expect(saved.map { $0.name == "CLI name" && !$0.enabled } == true)
        case .cliRemovalThenOwnerOff:
            #expect(!toggled)
            #expect(saved == nil)
            #expect(session.modesState.bannerMessage == SlackModesEditorState.removedModeBannerMessage)
            #expect(try fixture.settingsData() == settingsBeforeToggle)
        case .cliReplacementActivationThenOwnerOn:
            #expect(saved.map { $0.enabled && !$0.imported } == true)
            #expect(try fixture.activationIDs(for: target).isEmpty)
            #expect(try fixture.pendingIDs() == pendingBeforeToggle.filter { $0 == draftID })
        case .cliEnableThenOwnerOff:
            #expect(saved.map { !$0.enabled && $0.imported } == true)
            #expect(try fixture.pendingIDs() == pendingBeforeToggle)
            #expect(pendingBeforeToggle.contains(draftID))
        }
        if testCase != .cliReplacementActivationThenOwnerOn {
            #expect(try fixture.pendingIDs() == pendingBeforeToggle)
        }
    }

    /// Turning on one import consumes only that mode's activation records; another import's record and every
    /// document draft stay, and turning a mode off removes no record.
    @Test(arguments: [false, true])
    func enablingImportConsumesOnlyItsOwnActivationRecords(viaEditor: Bool) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let enabledID = try await fixture.importTemplate(thread: try fixture.newThread())
        let otherID = try await fixture.importTemplate(thread: try fixture.newThread())
        let ownDraft = try await fixture.stageDraft(enabledID, ["--does", "Drafted rule"])
        let builtInDraft = try await fixture.stageDraft(SlackMode.ownerDefault.id, ["--does", "Drafted built-in rule"])
        let ownActivation = try fixture.activationIDs(for: enabledID)
        let otherActivation = try fixture.activationIDs(for: otherID)
        #expect(ownActivation.count == 1 && otherActivation.count == 1)
        let pendingBefore = try fixture.pendingIDs()
        let session = try fixture.openSession()

        func setEnabled(_ enabled: Bool, _ id: String) throws {
            if viaEditor {
                try session.openEditor(id)
                session.modesState.activeDraft?.mode.enabled = enabled
                #expect(session.done())
            } else {
                #expect(session.toggle(enabled, id: id))
            }
        }

        try setEnabled(true, enabledID)
        #expect(try fixture.mode(enabledID).map { $0.enabled && !$0.imported } == true)
        #expect(try fixture.mode(otherID).map { !$0.enabled && $0.imported } == true)
        #expect(try fixture.pendingIDs() == pendingBefore.filter { !ownActivation.contains($0) })
        #expect(try fixture.activationIDs(for: otherID) == otherActivation)
        #expect(try fixture.pendingIDs().contains(ownDraft))
        #expect(try fixture.pendingIDs().contains(builtInDraft))

        let pendingAfterEnable = try fixture.pendingIDs()
        try setEnabled(false, enabledID)
        #expect(try fixture.mode(enabledID)?.enabled == false)
        #expect(try fixture.pendingIDs() == pendingAfterEnable)
    }

    /// Settings Save after CLI mode changes, with or without a refresh, keeps the CLI's modes and pending records.
    @Test(arguments: [false, true])
    func profileSaveAfterCliModeChangesKeepsCliModesAndPendingRecords(refreshBeforeSave: Bool) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let session = try fixture.openSession()
        session.form.name = "Work renamed"

        try await fixture.confirm("disable", ModesCLIFixture.sharedModeID)
        try await fixture.confirmDraft(SlackMode.ownerDefault.id, ["--does", "CLI built-in rule"])
        let importID = try await fixture.importTemplate(thread: try fixture.newThread())
        _ = try await fixture.stageDraft(ModesCLIFixture.sharedModeID, ["--does", "Pending document"])
        if refreshBeforeSave { try session.refresh() }
        let cliModes = try #require(try fixture.work().slack?.modes)
        let cliPending = try fixture.pendingIDs()

        try session.save()

        let saved = try fixture.work()
        #expect(saved.name == "Work renamed")
        #expect(saved.slack?.modes == cliModes)
        #expect(try fixture.pendingIDs() == cliPending)
        #expect(try fixture.activationIDs(for: importID).count == 1)
        #expect(session.form.slack?.modes == cliModes)
    }

    /// Done without edits writes nothing, so it cannot undo a CLI save made while the editor was open.
    @Test(arguments: [SlackMode.ownerDefault.id, ModesCLIFixture.sharedModeID])
    func doneWithoutEditsWritesNothing(_ modeID: String) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let session = try fixture.openSession()
        try session.openEditor(modeID)
        try await fixture.confirmDraft(modeID, ["--does", "Confirmed while open"])
        let settingsBeforeDone = try fixture.settingsData()

        #expect(session.done())

        #expect(session.modesState.activeDraft == nil)
        #expect(try fixture.settingsData() == settingsBeforeDone)
        #expect(try fixture.mode(modeID)?.does == "Confirmed while open")
    }

    /// A store failure shows inline and writes nothing.
    @Test func storeErrorsShowInlineAndWriteNothing() throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let session = try fixture.openSession()
        try fixture.store.update(id: "work") { profile in
            var detached = profile
            detached.slack = nil
            return detached
        }
        let settingsBefore = try fixture.settingsData()

        #expect(!session.toggle(false, id: ModesCLIFixture.sharedModeID))
        #expect(session.modesState.bannerIsError)
        #expect(session.modesState.bannerMessage == SlackModesEditorState.slackNotSavedMessage)

        try session.openEditor(ModesCLIFixture.sharedModeID)
        session.modesState.activeDraft?.mode.name = "Renamed"
        #expect(!session.done())
        #expect(session.modesState.activeDraft?.errorMessage == SlackModesEditorState.slackNotSavedMessage)
        #expect(try fixture.settingsData() == settingsBefore)
    }

    /// A profile that is not saved yet edits modes in the form, and the first Save writes them with the profile.
    @Test func newProfileEditsModesInFormAndSavesThemWithTheProfile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-modes-new-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(paths: DockPaths(root: root), locations: ProfileLocations(homeDirectory: root.path))
        var form = ProfileForm()
        form.id = "fresh"
        form.name = "Fresh"
        form.workingDirectory = root.path
        form.configPath = root.appendingPathComponent("fresh-config.json").path
        form.stateDirOverride = root.appendingPathComponent("fresh-state").path
        form.attachSlack()
        var modesState = SlackModesEditorState()
        let template = try #require(SlackMode.templates.first { $0.id == "answer-directly" })
        let added = try #require(modesState.addFromTemplate(template, into: &form, store: nil))
        let importIO = SlackModesPanelIO(
            chooseImportData: { try template.exported() },
            saveExportData: { _, _ in false }
        )
        let imported = try #require(modesState.importMode(using: importIO, into: &form, store: nil))
        #expect(modesState.setModeEnabled(true, id: imported.id, in: &form, store: nil))
        #expect(try store.load().profiles.isEmpty)

        var baseline = SlackOwnerMention()
        try SlackProfileEditorState.saveProfile(form: &form, baselineOwnerMention: &baseline, editing: false, store: store)

        let saved = try #require(try store.load().profiles.first { $0.id == "fresh" })
        #expect(saved.slack?.modes.map(\.id) == [SlackMode.ownerDefault.id, added.id, imported.id])
        #expect(saved.slack?.modes.last.map { $0.enabled && !$0.imported } == true)
    }

    enum ChannelEditCase: CaseIterable, Sendable {
        case builtInReply, builtInReplyToDefault, customFilterAdd, customFilterRemoveAndAdd, customReplyOverride
    }

    /// The owner edits one channel while the CLI confirms a change to another; Done keeps both, with or without a
    /// refresh in between.
    @Test(arguments: ChannelEditCase.allCases, [false, true])
    func ownerChannelEditKeepsCliChangesToOtherChannels(
        _ testCase: ChannelEditCase, refreshBeforeDone: Bool
    ) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        let builtIn = SlackMode.ownerDefault.id
        let shared = ModesCLIFixture.sharedModeID
        let builtInCase = testCase == .builtInReply || testCase == .builtInReplyToDefault
        let target = builtInCase ? builtIn : shared
        switch testCase {
        case .builtInReply, .builtInReplyToDefault:
            try await fixture.confirmDraft(builtIn, ["--channel-reply", "C01=notify"])
        case .customFilterAdd, .customFilterRemoveAndAdd:
            try await fixture.confirmDraft(shared, ["--channels", "C01"])
        case .customReplyOverride: break
        }
        let session = try fixture.openSession()
        try session.openEditor(target)
        switch testCase {
        case .builtInReply: session.modesState.activeDraft?.mode.channelReplyModes?["C01"] = .answerAndNotify
        case .builtInReplyToDefault: session.modesState.activeDraft?.mode.channelReplyModes?["C01"] = nil
        case .customFilterAdd: session.modesState.activeDraft?.channelsText = "C01, C03"
        case .customFilterRemoveAndAdd: session.modesState.activeDraft?.channelsText = "C03"
        case .customReplyOverride: session.modesState.activeDraft?.channelOverridesText = "C01=answer"
        }

        switch testCase {
        case .builtInReply, .builtInReplyToDefault, .customReplyOverride:
            try await fixture.confirmDraft(target, ["--channel-reply", "C02=notify"])
        case .customFilterAdd, .customFilterRemoveAndAdd:
            try await fixture.confirmDraft(shared, ["--channels", "C01,C02"])
        }
        if refreshBeforeDone { try session.refresh() }

        #expect(session.done())

        let saved = try #require(try fixture.mode(target))
        switch testCase {
        case .builtInReply, .customReplyOverride:
            #expect(saved.channelReplyModes == ["C01": .answerAndNotify, "C02": .notifyOnly])
        case .builtInReplyToDefault:
            #expect(saved.channelReplyModes == ["C02": .notifyOnly])
        case .customFilterAdd:
            #expect(saved.channels == ["C01", "C02", "C03"])
        case .customFilterRemoveAndAdd:
            #expect(saved.channels == ["C02", "C03"])
        }
        #expect(session.form.slack?.modes == (try fixture.work().slack?.modes))
    }

    /// A saved profile whose Slack settings are not saved yet asks for a profile Save instead of offering mode
    /// actions.
    @Test func modesSectionAsksForProfileSaveBeforeSlackIsSaved() throws {
        let profile = DoriProfile(
            id: "work", name: "Work", workingDirectory: "~/work",
            slack: SlackSettings(appName: "Godori", ownerName: "Geonhee")
        )
        let harness = HostedModesHarness(form: ProfileForm(profile))
        let inertIO = SlackModesPanelIO(chooseImportData: { nil }, saveExportData: { _, _ in false })
        let hosted = render(HostedModesFormView(harness: harness, panelIO: inertIO, requiresProfileSave: true))
        defer { close(hosted) }

        let labels = renderedStrings(in: hosted.view)
        #expect(labels.contains(SlackModesEditorState.slackNotSavedMessage))
        #expect(!labels.contains("Owner mention default"))
        #expect(nsButtons(in: hosted.view).isEmpty)
        #expect(switches(in: hosted.view).isEmpty)
    }

    enum UnsavedSlackCase: CaseIterable, Sendable { case attachedInOpenForm, staleFormAfterSlackDetached }

    /// Saving a profile whose Slack settings are not on disk writes the built-in mode alone and no pending records,
    /// never the form's copy of modes.
    @Test(arguments: UnsavedSlackCase.allCases)
    func profileSaveWithoutSavedSlackWritesOnlyTheBuiltInMode(_ testCase: UnsavedSlackCase) async throws {
        let fixture = try ModesCLIFixture()
        defer { fixture.remove() }
        func detachSlackOnDisk() throws {
            try fixture.store.update(id: "work") { profile in
                var detached = profile
                detached.slack = nil
                return detached
            }
        }
        let session: ModesCLIFixture.Session
        switch testCase {
        case .attachedInOpenForm:
            try detachSlackOnDisk()
            session = try fixture.openSession()
            #expect(session.form.slack == nil)
            session.form.attachSlack()
            let template = try #require(SlackMode.templates.first { $0.id == "answer-directly" })
            #expect(session.modesState.addFromTemplate(template, into: &session.form, store: nil) != nil)
            #expect(session.modesState.setModeEnabled(false, id: SlackMode.ownerDefault.id, in: &session.form, store: nil))
        case .staleFormAfterSlackDetached:
            _ = try await fixture.importTemplate(thread: try fixture.newThread())
            session = try fixture.openSession()
            #expect(try fixture.pendingIDs().count == 1)
            try detachSlackOnDisk()
        }
        session.form.name = "Work renamed"

        try session.save()

        let saved = try fixture.work()
        #expect(saved.name == "Work renamed")
        #expect(saved.slack?.modes == [.ownerDefault])
        #expect(try fixture.pendingIDs().isEmpty)
    }
}

/// A work profile in a temporary dock root, driven by the real CLI and the Settings modes state.
@MainActor
private final class ModesCLIFixture {
    nonisolated static let sharedModeID = "mode-shared"

    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("dori-dock-modes-race-\(UUID().uuidString)", isDirectory: true)
    let paths: DockPaths
    let store: SettingsStore
    let profile: DoriProfile
    let cli: DockCLI

    init() throws {
        paths = DockPaths(root: root)
        store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))
        var shared = SlackMode()
        shared.id = Self.sharedModeID
        shared.name = "Shared mode"
        shared.situation = .appMention
        shared.when = "Someone mentions the app."
        shared.does = "Original"
        var slack = SlackSettings(appName: "Godori", ownerName: "Geonhee")
        slack.modes.append(shared)
        profile = DoriProfile(
            id: "work",
            name: "Work",
            workingDirectory: root.path,
            configPath: root.appendingPathComponent("work-config.json").path,
            stateDirOverride: root.appendingPathComponent("work-state").path,
            slack: slack
        )
        cli = DockCLI(paths: paths)
        try store.save(DockSettings(profiles: [profile]))
        try SlackCredentialStore(paths: paths, profileId: "work").save(kind: .bot, token: "xoxb-fake-token")
    }

    var modesStore: SlackModesStore { SlackModesStore(profileId: "work", settingsStore: store) }

    func remove() { try? FileManager.default.removeItem(at: root) }

    func newThread() throws -> String {
        try ThreadService(profile: profile, paths: paths, now: { .distantPast })
            .send(text: "Start thread", source: .text, threadId: nil)
    }

    /// A later owner message in the thread authorizes its staged draft.
    func approve(_ thread: String) throws {
        _ = try ThreadService(profile: profile, paths: paths, now: { .distantFuture })
            .send(text: "Approved", source: .text, threadId: thread)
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

    func stageDraft(_ modeID: String, _ flags: [String]) async throws -> String {
        let result = await run(["draft", "--mode-id", modeID] + flags, thread: try newThread())
        #expect(result.exitCode == 0)
        return try #require(jsonID(result))
    }

    func confirmDraft(_ modeID: String, _ flags: [String]) async throws {
        let thread = try newThread()
        let staged = await run(["draft", "--mode-id", modeID] + flags, thread: thread)
        #expect(staged.exitCode == 0)
        try await confirmStaged(staged, thread: thread)
    }

    /// Stages `enable`, `disable` or `remove` and confirms it after a later owner message.
    func confirm(_ action: String, _ modeID: String, thread: String? = nil) async throws {
        let thread = try thread ?? newThread()
        let staged = await run([action, modeID], thread: thread)
        #expect(staged.exitCode == 64)
        try await confirmStaged(staged, thread: thread)
    }

    private func confirmStaged(_ staged: CLIResult, thread: String) async throws {
        let draftID = try #require(jsonID(staged))
        try approve(thread)
        let confirmed = await run(["confirm", "--draft", draftID], thread: thread)
        #expect(confirmed.exitCode == 0)
    }

    func work() throws -> DoriProfile { try #require(store.load().profiles.first { $0.id == "work" }) }

    func mode(_ id: String) throws -> SlackMode? { try work().slack?.modes.first { $0.id == id } }

    func settingsData() throws -> Data { try Data(contentsOf: paths.settingsFile) }

    private func pending() throws -> [[String: Any]] {
        let raw = try JSONSerialization.jsonObject(with: settingsData()) as? [String: Any]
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

    /// One open Settings profile sheet on the work profile.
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
            baselineMention = opened.slack?.ownerMention ?? SlackOwnerMention()
            mentionState = SlackOwnerMentionEditorState(ownerMention: baselineMention)
        }

        func toggle(_ enabled: Bool, id: String) -> Bool {
            modesState.setModeEnabled(enabled, id: id, in: &form, store: fixture.modesStore)
        }

        func openEditor(_ id: String) throws {
            modesState.beginEditing(try #require(form.slack?.modes.first { $0.id == id }))
        }

        func done() -> Bool {
            modesState.commitActiveDraft(into: &form, store: fixture.modesStore)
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
