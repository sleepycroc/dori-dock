import DoriDockCore
import Foundation
import Testing

struct SettingsFormTests {
    @Test func editingPreservesValuesAndClearsOptionalFields() {
        let profile = DoriProfile(
            id: "work", name: "Work", workingDirectory: "~/Projects",
            configPath: "~/work.json", stateDirOverride: "~/state", runtime: .herdr, leadSession: "pane-1"
        )
        var form = ProfileForm(profile)
        #expect(form.profile == profile)
        form.configPath = ""
        form.stateDirOverride = ""
        form.leadSession = "  "
        #expect(form.profile.configPath == DoriProfile.defaultConfigPath)
        #expect(form.profile.stateDirOverride == nil)
        #expect(form.profile.leadSession == nil)
        #expect(ProfileForm().configPath == DoriProfile.defaultConfigPath)
    }

    @Test func deliveryChoiceBuildsTheProfileDelivery() {
        let profile = DoriProfile(
            id: "work", name: "Work", workingDirectory: "~", delivery: .omoThread(thread: "lead")
        )
        var form = ProfileForm(profile)
        #expect(form.profile == profile)
        form.omoThread = " lead-2 \n"
        #expect(form.profile.delivery == .omoThread(thread: "lead-2"))
        form.delivery = .inboundFile
        #expect(form.profile.delivery == .inboundFile)
        #expect(ProfileForm().profile.delivery == .inboundFile)
        #expect(SettingsValidationError.invalidOmoThread("work").formField == .omoThread)
    }

    @Test func omoEnvironmentParsesSavesAndRejectsMalformedPairs() throws {
        let profile = DoriProfile(
            id: "work", name: "Work", workingDirectory: "~",
            delivery: .omoThread(thread: "lead", environment: ["B": "2", "OMO_GPT_ACCOUNT": "personal"])
        )
        var form = ProfileForm(profile)
        #expect(form.omoEnvironment == "B=2 OMO_GPT_ACCOUNT=personal")
        #expect(form.profile == profile)
        form.omoEnvironment = "  OMO_GPT_ACCOUNT=personal\n URL=a=b "
        #expect(form.parsedEnvironment == ["OMO_GPT_ACCOUNT": "personal", "URL": "a=b"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(paths: DockPaths(root: root), locations: ProfileLocations(homeDirectory: root.path))
        try store.save(DockSettings(profiles: [form.profile]))
        #expect(try store.load().profiles == [form.profile])
        for text in ["FLAG", "=x", "1A=x", "A-B=x"] {
            form.omoEnvironment = text
            #expect(throws: SettingsValidationError.invalidOmoEnvironment("work")) {
                try store.save(DockSettings(profiles: [form.profile]))
            }
        }
        #expect(SettingsValidationError.invalidOmoEnvironment("work").formField == .omoEnvironment)
        form.omoEnvironment = " "
        #expect(form.profile.delivery == .omoThread(thread: "lead"))
    }

    @Test func storeFailuresIdentifyTheFieldWithoutChangingSavedProfiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(paths: DockPaths(root: root), locations: ProfileLocations(homeDirectory: root.path))
        let saved = DoriProfile(id: "one", name: "One", workingDirectory: "~/work")
        try store.add(saved)

        func check(_ field: ProfileForm.Field, change: (inout ProfileForm) -> Void) throws {
            var form = ProfileForm(saved)
            form.id = "two"
            form.configPath = "~/two.json"
            change(&form)
            do {
                try store.add(form.profile)
                Issue.record("Unexpectedly saved \(form.profile)")
            } catch let error as SettingsValidationError {
                #expect(error.formField == field)
            }
        }

        try check(.id) { $0.id = "Not valid" }
        try check(.id) { $0.id = saved.id }
        try check(.name) { $0.name = " " }
        try check(.workingDirectory) { $0.workingDirectory = "relative" }
        try check(.configPath) { $0.configPath = "relative.json" }
        try check(.configPath) { $0.configPath = "" }
        try check(.stateDirOverride) { $0.stateDirOverride = "relative" }
        try check(.stateDirOverride) { _ in } // Both use the default state directory.
        let config = root.appendingPathComponent("two.json")
        try Data(#"{"stateDir":"relative"}"#.utf8).write(to: config)
        try check(.stateDirOverride) { _ in }
        try Data("invalid".utf8).write(to: config)
        try check(.configPath) { _ in }
        #expect(try store.load().profiles == [saved])
        #expect(SettingsValidationError.unknownProfile("missing").formField == .id)
    }

    @Test func reconcileModesPreservesLocalAddsEditsTogglesAndDeletesAgainstConcurrentSaves() throws {
        var existingKeep = SlackMode()
        existingKeep.id = "mode-untouched"
        existingKeep.name = "Untouched mode"
        existingKeep.situation = .appMention
        existingKeep.when = "Someone mentions the app."
        existingKeep.does = "Answer briefly."

        var existingEdit = SlackMode()
        existingEdit.id = "mode-edited"
        existingEdit.name = "Before edit"
        existingEdit.situation = .directMessage
        existingEdit.when = "Direct message arrives."
        existingEdit.does = "Old behavior."

        var existingToggle = SlackMode()
        existingToggle.id = "mode-toggled"
        existingToggle.name = "Toggled mode"
        existingToggle.situation = .anySlack
        existingToggle.when = "Any message."
        existingToggle.does = "Check first."
        existingToggle.enabled = true

        var existingDelete = SlackMode()
        existingDelete.id = "mode-deleted"
        existingDelete.name = "Deleted mode"
        existingDelete.situation = .appMention
        existingDelete.when = "To be deleted."
        existingDelete.does = "Delete me."

        var initialSlack = SlackSettings(appName: "Godori", ownerName: "Owner")
        initialSlack.modes = [.ownerDefault, existingKeep, existingEdit, existingToggle, existingDelete]
        let initialProfile = DoriProfile(id: "work", name: "Work", workingDirectory: "~/work", slack: initialSlack)

        var form = ProfileForm(initialProfile)
        #expect(form.baselineModes == initialSlack.modes)

        // Local edits in the open form: edit one mode, toggle one off, delete one, and add a new mode.
        let editIndex = try #require(form.slack?.modes.firstIndex(where: { $0.id == "mode-edited" }))
        form.slack?.modes[editIndex].name = "Edited locally"
        form.slack?.modes[editIndex].does = "Updated locally."
        form.slack?.modes[editIndex].replyMode = .notifyOnly

        let toggleIndex = try #require(form.slack?.modes.firstIndex(where: { $0.id == "mode-toggled" }))
        form.slack?.modes[toggleIndex].enabled = false

        form.slack?.modes.removeAll { $0.id == "mode-deleted" }

        var localAdded = SlackMode()
        localAdded.id = "mode-local-add"
        localAdded.name = "Added in UI"
        localAdded.situation = .ownerMention
        localAdded.when = "Someone asks in #ops."
        localAdded.does = "Notify only."
        localAdded.channels = ["C01OPS"]
        form.slack?.modes.append(localAdded)

        // Concurrent CLI save: modifies built-in mode, modifies untouched mode, modifies the mode we deleted locally,
        // modifies the mode we edited locally, and adds a brand-new CLI mode.
        var cliSlack = initialSlack
        cliSlack.ownerMode.does = "CLI built-in rule"
        if let keepIdx = cliSlack.modes.firstIndex(where: { $0.id == "mode-untouched" }) {
            cliSlack.modes[keepIdx].does = "Updated by CLI."
        }
        if let editIdx = cliSlack.modes.firstIndex(where: { $0.id == "mode-edited" }) {
            cliSlack.modes[editIdx].does = "CLI competing edit."
        }
        if let delIdx = cliSlack.modes.firstIndex(where: { $0.id == "mode-deleted" }) {
            cliSlack.modes[delIdx].does = "CLI touched deleted mode."
        }
        var cliAdded = SlackMode()
        cliAdded.id = "mode-cli-add"
        cliAdded.name = "Added by CLI"
        cliAdded.situation = .appMention
        cliAdded.when = "CLI condition."
        cliAdded.does = "CLI action."
        cliSlack.modes.append(cliAdded)

        form.reconcileModes(with: cliSlack)

        let reconciled = try #require(form.slack?.modes)
        #expect(reconciled.map(\.id) == [
            "owner-mention-default",
            "mode-untouched",
            "mode-edited",
            "mode-toggled",
            "mode-cli-add",
            "mode-local-add",
        ])
        // Built-in mode and mode-untouched were untouched in form, so CLI updates came through.
        #expect(form.slack?.ownerMode.does == "CLI built-in rule")
        #expect(reconciled.first(where: { $0.id == "mode-untouched" })?.does == "Updated by CLI.")
        // Locally edited mode merges per field: local name/replyMode win; the CLI also changed `does`, so disk wins.
        let editedAfter = try #require(reconciled.first(where: { $0.id == "mode-edited" }))
        #expect(editedAfter.name == "Edited locally")
        #expect(editedAfter.does == "CLI competing edit.")
        #expect(editedAfter.replyMode == .notifyOnly)
        // Locally toggled mode keeps local toggle.
        #expect(reconciled.first(where: { $0.id == "mode-toggled" })?.enabled == false)
        // Locally deleted mode stays deleted.
        #expect(!reconciled.contains(where: { $0.id == "mode-deleted" }))
        // Both CLI-added and locally-added modes exist.
        #expect(reconciled.contains(where: { $0.id == "mode-cli-add" }))
        #expect(reconciled.contains(where: { $0.id == "mode-local-add" }))
        // Baseline advances to latest saved modes so subsequent external updates compare cleanly.
        #expect(form.baselineModes == cliSlack.modes)

        // If the CLI removes a mode that was already saved when the form opened (even if edited locally),
        // the confirmed disk deletion wins and the local edit is dropped rather than resurrecting the deleted mode.
        var cliRemovedEdited = cliSlack
        cliRemovedEdited.modes.removeAll { $0.id == "mode-edited" }
        form.reconcileModes(with: cliRemovedEdited)
        #expect(form.slack?.modes.contains(where: { $0.id == "mode-edited" }) == false)

        // If the CLI removes a mode that the user did NOT touch (mode-untouched), the CLI removal applies.
        var cliRemovedUntouched = cliRemovedEdited
        cliRemovedUntouched.modes.removeAll { $0.id == "mode-untouched" }
        form.reconcileModes(with: cliRemovedUntouched)
        #expect(form.slack?.modes.contains(where: { $0.id == "mode-untouched" }) == false)
    }

    @Test func reconcileModesPerFieldPreservesConcurrentCliRuleAndDropsEditsToCliRemovedModes() throws {
        var mode = SlackMode()
        mode.id = "mode-shared"
        mode.name = "Shared mode"
        mode.situation = .appMention
        mode.when = "Someone mentions the app."
        mode.does = "Original"
        mode.enabled = true

        var removable = SlackMode()
        removable.id = "mode-removed"
        removable.name = "Removable"
        removable.situation = .directMessage
        removable.when = "Direct message."
        removable.does = "Keep brief."

        var initialSlack = SlackSettings(appName: "Godori", ownerName: "Owner")
        initialSlack.modes = [.ownerDefault, mode, removable]
        var form = ProfileForm(DoriProfile(id: "work", name: "Work", workingDirectory: "~/work", slack: initialSlack))

        // Local edits: turn `mode-shared` off without touching `does`, and rename `mode-removed`.
        let sharedIndex = try #require(form.slack?.modes.firstIndex(where: { $0.id == "mode-shared" }))
        form.slack?.modes[sharedIndex].enabled = false
        let removedIndex = try #require(form.slack?.modes.firstIndex(where: { $0.id == "mode-removed" }))
        form.slack?.modes[removedIndex].name = "Renamed locally"

        // Concurrent CLI saves: confirm a new `does` rule on `mode-shared` and confirm removal of `mode-removed`.
        var latest = initialSlack
        if let idx = latest.modes.firstIndex(where: { $0.id == "mode-shared" }) {
            latest.modes[idx].does = "Confirmed rule"
        }
        latest.modes.removeAll { $0.id == "mode-removed" }

        form.reconcileModes(with: latest)

        let reconciled = try #require(form.slack?.modes)
        let mergedShared = try #require(reconciled.first(where: { $0.id == "mode-shared" }))
        #expect(mergedShared.enabled == false)
        #expect(mergedShared.does == "Confirmed rule")
        #expect(!reconciled.contains(where: { $0.id == "mode-removed" }))
    }
}
