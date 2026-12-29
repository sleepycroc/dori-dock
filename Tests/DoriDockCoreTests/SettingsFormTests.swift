import DoriDockCore
import Foundation
import Testing

struct SettingsFormTests {
    @Test func renamePreservesBlocksAndDeletedViews() {
        var blocks = DockBlocks()
        blocks.rules = [.init(name: "Quiet", when: .appMention, action: .notifyOnly)]
        blocks.statuses = [.init(name: "Review")]
        blocks.views = []
        var form = ProfileForm(DoriProfile(id: "work", name: "Work", workingDirectory: "~", blocks: blocks))
        form.name = "Renamed"
        #expect(form.profile.blocks == blocks)
    }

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
}
