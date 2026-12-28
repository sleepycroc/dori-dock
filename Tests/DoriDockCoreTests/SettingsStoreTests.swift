import Darwin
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

    @Test func legacySettingsPreserveLocaleAndDefaultBothEngines() throws {
        try withStore { store in
            try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
            let json = #"{"profiles":[],"hotkey":{"keyCode":12,"modifiers":256},"speechLocale":"fr-FR"}"#
            try Data(json.utf8).write(to: paths.settingsFile)
            let settings = try store.load()
            #expect(settings.speechLocale == "fr-FR")
            #expect(settings.hotkey == HotkeySetting(keyCode: 12, modifiers: 256))
            #expect(settings.voice.autoSend && settings.voice.speakReplies)
            #expect(settings.voice.recognition == .system)
            #expect(settings.voice.speech == .system)
        }
    }

    @Test func deliveryRoundTripsAndOlderProfilesUseTheInboundFile() throws {
        try withStore { store in
            try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
            let legacy = """
            {"profiles":[{"id":"work","name":"Work","workingDirectory":"~/work","configPath":"~/.dori/config.json",
            "runtime":"hc"}],"hotkey":{"keyCode":49,"modifiers":2048},"speechLocale":"ko-KR"}
            """
            try Data(legacy.utf8).write(to: paths.settingsFile)
            #expect(try store.load().profiles == [work])
            var omo = work
            omo.delivery = .omoThread(thread: "01a2-lead")
            try store.save(DockSettings(profiles: [omo]))
            #expect(try store.load().profiles == [omo])
            for thread in ["", "-lead", "two words", "line\nbreak"] {
                var invalid = work
                invalid.delivery = .omoThread(thread: thread)
                #expect(throws: SettingsValidationError.invalidOmoThread(work.id)) {
                    try store.save(DockSettings(profiles: [invalid]))
                }
            }
            #expect(try store.load().profiles == [omo])
        }
    }

    @Test(arguments: ["steer", "follow-up", nil])
    func omoProfilesIgnoreLegacyModeAndOmitItOnSave(mode: String?) throws {
        let field = mode.map { #","mode":"\#($0)""# } ?? ""
        let json = """
        {"id":"work","name":"Work","workingDirectory":"~/work","configPath":"~/.dori/config.json",
         "runtime":"hc","delivery":{"type":"omoThread","thread":"lead",
         "environment":{"OMO_GPT_ACCOUNT":"personal"}\(field)}}
        """
        let profile = try JSONDecoder().decode(DoriProfile.self, from: Data(json.utf8))
        #expect(profile.delivery == .omoThread(thread: "lead", environment: ["OMO_GPT_ACCOUNT": "personal"]))
        let data = try JSONEncoder().encode(profile)
        let saved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let delivery = try #require(saved["delivery"] as? [String: Any])
        #expect(delivery["mode"] == nil)
        #expect(try JSONDecoder().decode(DoriProfile.self, from: data) == profile)
    }

    @Test func partialVoiceSettingsUseDefaultsForOmittedFields() throws {
        let json = """
        {"autoSend":false,"speech":{"type":"server","server":{"baseURL":"https://voice.test","model":"say","voice":"a"}}}
        """
        let voice = try JSONDecoder().decode(VoiceSettings.self, from: Data(json.utf8))
        let server = SpeechServer(baseURL: "https://voice.test", model: "say", voice: "a")
        #expect(voice == VoiceSettings(autoSend: false, speech: .server(server)))
    }

    @Test func independentSpeechServersRoundTrip() throws {
        try withStore { store in
            let voice = VoiceSettings(
                autoSend: false, speakReplies: false,
                recognition: .server(SpeechServer(baseURL: "http://localhost/v1", model: "listen")),
                speech: .server(SpeechServer(baseURL: "https://voice.test", model: "say", voice: "b"))
            )
            try store.save(DockSettings(voice: voice))
            #expect(try store.load().voice == voice)
        }
    }

    @Test func invalidServersCannotReplaceSavedSettings() throws {
        try withStore { store in
            for url in ["relative", "ftp://voice.test", "https:///path", "https://user:pass@voice.test"] {
                let server = SpeechServer(baseURL: url, model: "listen")
                #expect(throws: SettingsValidationError.invalidSpeechURL) {
                    try store.save(DockSettings(voice: VoiceSettings(recognition: .server(server))))
                }
            }
            let blank = SpeechServer(baseURL: "https://voice.test", model: " \n")
            #expect(throws: SettingsValidationError.emptySpeechModel) {
                try store.save(DockSettings(voice: VoiceSettings(speech: .server(blank))))
            }
            #expect(!FileManager.default.fileExists(atPath: paths.settingsFile.path))
        }
    }

    @Test func corruptedSettingsAreNotTreatedAsMissing() throws {
        try withStore { store in
            try store.save(DockSettings())
            try Data("{".utf8).write(to: paths.settingsFile)
            #expect(throws: DecodingError.self) { try store.load() }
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
            #expect(throws: SettingsValidationError.relativePath(id: work.id, field: "working directory")) {
                try store.add(relative)
            }
            relative = work
            relative.configPath = "config.json"
            #expect(throws: SettingsValidationError.relativePath(id: work.id, field: "config file")) {
                try store.add(relative)
            }
            relative = work
            relative.stateDirOverride = "state"
            #expect(throws: SettingsValidationError.relativePath(id: work.id, field: "state directory override")) {
                try store.add(relative)
            }
        }
    }

    @Test func emptyConfigPathUsesDefaultConfig() throws {
        try withStore { store in
            var profile = work
            profile.configPath = ""
            try store.add(profile)
            #expect(try store.load().profiles == [work])
        }
    }

    @Test func emptyOverrideIsStoredAsNil() throws {
        try withStore { store in
            var profile = work
            profile.stateDirOverride = ""
            try store.add(profile)
            #expect(try store.load().profiles == [work])
        }
    }

    @Test func unreadableConfigIdentifiesProfileOnAddAndUpdate() throws {
        try withStore { store in
            let config = home.appendingPathComponent("broken.json")
            try Data("[]".utf8).write(to: config)
            var profile = work
            profile.configPath = config.path
            let error = SettingsValidationError.unreadableConfig(
                id: work.id, path: config.path, reason: "not a JSON object"
            )
            #expect(throws: error) { try store.add(profile) }
            try store.add(work)
            profile.stateDirOverride = "~/state"
            #expect(throws: error) { try store.update(profile) }
            #expect(try store.load().profiles == [work])
        }
    }

    @Test func corruptedConfigDoesNotPreventListingSelectionOrRemoval() throws {
        try withStore { store in
            try store.add(work)
            try store.select(work.id)
            var updated = work
            updated.name = "Updated"
            updated.configPath = "~/work.json"
            updated.stateDirOverride = "~/state"
            let config = home.appendingPathComponent("work.json")
            try Data("{}".utf8).write(to: config)
            try store.update(updated)
            #expect(try store.load() == DockSettings(profiles: [updated], selectedProfileId: work.id))
            try Data("[]".utf8).write(to: config)
            #expect(try store.load().profiles == [updated])
            try store.select(nil)
            try store.select(work.id)
            try store.remove(work.id)
            #expect(try store.load() == DockSettings())
        }
    }

    @Test func unknownSelectionIsRejected() throws {
        try withStore { store in
            #expect(throws: SettingsValidationError.unknownProfile("missing")) { try store.select("missing") }
        }
    }

    @Test func lockedTransformUpdateSerializesOnDataRootAndSeesLatestSettings() throws {
        try withStore { store in
            var initial = work
            initial.slack = SlackSettings(appName: "Godori", ownerName: "Geonhee")
            try store.add(initial)
            let targetId = initial.id

            let lockFD = open(paths.root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            #expect(lockFD >= 0)
            defer { if lockFD >= 0 { close(lockFD) } }
            #expect(flock(lockFD, LOCK_EX) == 0)

            let finished = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var workerError: Error?
            let worker = Thread {
                do {
                    try store.update(id: targetId) { latest in
                        var updated = latest
                        updated.name = "Renamed Under Lock"
                        return updated
                    }
                } catch {
                    workerError = error
                }
                finished.signal()
            }
            worker.start()

            // Commit a separate ownerMention write while lockFD holds LOCK_EX; worker must wait until unlock.
            #expect(finished.wait(timeout: .now() + 0.05) == .timedOut)
            var concurrent = try store.load()
            concurrent.profiles[0].slack?.ownerMention.rules = "CLI rule written under lock"
            try store.save(concurrent)
            #expect(flock(lockFD, LOCK_UN) == 0)

            #expect(finished.wait(timeout: .now() + 5) == .success)
            if let workerError { throw workerError }

            let final = try #require(try store.load().profiles.first)
            #expect(final.name == "Renamed Under Lock")
            #expect(final.slack?.ownerMention.rules == "CLI rule written under lock")
        }
    }
}
