import DoriDockCore
import Foundation
import Testing

struct SettingsStoreTests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var paths: DockPaths { DockPaths(root: home.appendingPathComponent("dock")) }
    private let work = DoriProfile(id: "work", name: "Work", workingDirectory: "~/work")

    private func withStore(_ test: (SettingsStore) throws -> Void) throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer {
            do { try FileManager.default.removeItem(at: home) }
            catch { Issue.record(error) }
        }
        try test(SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: home.path)))
    }

    @Test func missingFileReturnsDefaultsWithoutCreatingRoot() throws {
        try withStore { store in
            let settings = try store.load()
            #expect(settings.profiles.isEmpty)
            #expect(settings.selectedProfileId == nil)
            #expect(settings.speechLocale == "ko-KR")
            #expect(settings.hotkey == HotkeySetting(keyCode: 49, modifiers: 2048))
            #expect(!FileManager.default.fileExists(atPath: paths.root.path))
        }
    }

    @Test func customSettingsRoundTripThroughJSON() throws {
        try withStore { store in
            let settings = DockSettings(
                profiles: [work], selectedProfileId: work.id,
                hotkey: HotkeySetting(keyCode: 12, modifiers: 256), speechLocale: "en-US"
            )
            try store.save(settings)
            #expect(try store.load() == settings)
        }
    }

    @Test func corruptedSettingsAreNotTreatedAsMissing() throws {
        try withStore { store in
            try store.save(DockSettings())
            try Data("{".utf8).write(to: paths.settingsFile)
            #expect(throws: DecodingError.self) { try store.add(work) }
            #expect(try Data(contentsOf: paths.settingsFile) == Data("{".utf8))
        }
    }

    @Test func duplicateIdRefusedWithoutReplacingProfile() throws {
        try withStore { store in
            try store.add(work)
            let duplicate = DoriProfile(
                id: work.id, name: "Other", workingDirectory: "~",
                configPath: "~/other.json", stateDirOverride: "~/other"
            )
            #expect(throws: SettingsValidationError.duplicateId(work.id)) { try store.add(duplicate) }
            #expect(try store.load().profiles == [work])
        }
    }

    @Test func expandedConfigAliasesConflictEvenWithSeparateStates() throws {
        try withStore { store in
            let other = DoriProfile(
                id: "other", name: "Other", workingDirectory: "~",
                configPath: home.appendingPathComponent(".dori/config.json").path, stateDirOverride: "~/other"
            )
            #expect(throws: SettingsValidationError.sharedConfigPath(other.configPath)) {
                try store.save(DockSettings(profiles: [work, other]))
            }
        }
    }

    @Test func updateCannotShareConfigDerivedStateWithOverride() throws {
        try withStore { store in
            try Data(#"{"stateDir":"~/shared"}"#.utf8).write(to: home.appendingPathComponent("other.json"))
            let state = home.appendingPathComponent("shared").path
            var first = work
            first.stateDirOverride = state
            var other = DoriProfile(
                id: "other", name: "Other", workingDirectory: "~",
                configPath: "~/other.json", stateDirOverride: "~/separate"
            )
            try store.save(DockSettings(profiles: [first, other]))
            other.stateDirOverride = nil
            #expect(throws: SettingsValidationError.sharedStateDirectory(state)) { try store.update(other) }
            #expect(try store.load().profiles.last?.stateDirOverride == "~/separate")
        }
    }

    @Test func invalidProfileFieldsAreRejected() throws {
        try withStore { store in
            for id in ["", "-work", "Work", "a/b", "a\n", String(repeating: "a", count: 41)] {
                var invalid = work
                invalid.id = id
                #expect(throws: SettingsValidationError.invalidId(id)) { try store.add(invalid) }
            }
            var blank = work
            blank.name = " \n"
            #expect(throws: SettingsValidationError.emptyName(work.id)) { try store.add(blank) }
            var relative = work
            relative.workingDirectory = "work"
            #expect(throws: SettingsValidationError.self) { try store.add(relative) }
            relative = work
            relative.configPath = "config.json"
            #expect(throws: SettingsValidationError.self) { try store.add(relative) }
            relative = work
            relative.stateDirOverride = "state"
            #expect(throws: SettingsValidationError.self) { try store.add(relative) }
        }
    }

    @Test func removalClearsSelectionEvenWhenConfigBecomesUnreadable() throws {
        try withStore { store in
            try store.add(work)
            try store.select(work.id)
            var updated = work
            updated.name = "Updated"
            updated.configPath = "~/work.json"
            updated.stateDirOverride = "~/state"
            try store.update(updated)
            #expect(try store.load() == DockSettings(profiles: [updated], selectedProfileId: work.id))
            try Data("[]".utf8).write(to: home.appendingPathComponent("work.json"))
            #expect(throws: SettingsValidationError.self) { try store.load() }
            try store.remove(work.id)
            #expect(try store.load() == DockSettings())
        }
    }

    @Test func unknownSelectionIsRejected() throws {
        try withStore { store in
            #expect(throws: SettingsValidationError.unknownProfile("missing")) { try store.select("missing") }
        }
    }
}
