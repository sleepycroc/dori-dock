import DoriDockCore
@testable import DoriDockApp
import Foundation
import Testing

private actor MockSlackTransport: SlackTransport {
    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let body = switch request.value(forHTTPHeaderField: "Authorization") ?? "" {
        case "Bearer xoxb-valid":
            #"{"ok":true,"team":"Acme","team_id":"T01","user_id":"U01","api_app_id":"A01","user":"godori"}"#
        case "Bearer xapp-valid":
            #"{"ok":true,"api_app_id":"A01"}"#
        case "Bearer xoxp-valid":
            #"{"ok":true,"team_id":"T01","user_id":"UOWNER","app_id":"A01"}"#
        default:
            #"{"ok":false,"error":"invalid_auth"}"#
        }
        return slackResponse(body, for: request)
    }
}

private let validBotIdentity = #"{"ok":true,"team":"Acme","team_id":"T01","user_id":"U01","api_app_id":"A01","user":"godori"}"#

private func slackResponse(_ body: String, for request: URLRequest) -> (Data, HTTPURLResponse) {
    let url = request.url ?? URL(string: "https://slack.com/api/auth.test")!
    return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
}

/// Holds every Slack request until `release()`, announcing each arrival on `arrivals`.
private actor GatedSlackTransport: SlackTransport {
    nonisolated let arrivals: AsyncStream<Void>
    private nonisolated let arrival: AsyncStream<Void>.Continuation
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var released = false

    init() {
        (arrivals, arrival) = AsyncStream.makeStream()
    }

    nonisolated func finishArrivals() {
        arrival.finish()
    }

    func release() {
        released = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        arrival.yield()
        if !released {
            await withCheckedContinuation { waiting.append($0) }
        }
        return slackResponse(validBotIdentity, for: request)
    }
}

/// Records what settings.json holds while each Slack request is in flight.
private actor ObservingSlackTransport: SlackTransport {
    let store: SettingsStore
    private(set) var observed: [DockSettings] = []

    init(store: SettingsStore) {
        self.store = store
    }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        observed.append(try store.load())
        return slackResponse(validBotIdentity, for: request)
    }
}

private func scratchStore() -> (root: URL, paths: DockPaths, store: SettingsStore) {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let paths = DockPaths(root: root)
    return (root, paths, SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path)))
}

private func savedWorkProfile() -> DoriProfile {
    DoriProfile(
        id: "work", name: "Work", workingDirectory: "~/work", configPath: "~/work.json",
        slack: SlackSettings(appName: "SavedApp", ownerName: "Geonhee")
    )
}

@MainActor
struct SlackSettingsUITests {
    @Test func tokenDraftWritesOnlyThroughCredentialStoreAndClearsInput() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DockPaths(root: root)

        var draft = SlackTokenDraft(kind: .bot)
        draft.refresh(profileId: "work", paths: paths)
        #expect(draft.stored == false)

        draft.input = "xapp-wrong-prefix"
        #expect(draft.save(profileId: "work", paths: paths) == false)
        #expect(draft.isError == true)
        #expect(draft.stored == false)

        draft.input = "xoxb-secret-token"
        #expect(draft.save(profileId: "work", paths: paths) == true)
        #expect(draft.input.isEmpty)
        #expect(draft.stored == true)
        #expect(draft.isError == false)
        #expect(!draft.message.contains("xoxb-secret-token"))

        let store = SlackCredentialStore(paths: paths, profileId: "work")
        #expect(try store.load(kind: .bot) == "xoxb-secret-token")
        #expect(!FileManager.default.fileExists(atPath: paths.settingsFile.path))

        #expect(draft.remove(profileId: "work", paths: paths) == true)
        #expect(draft.stored == false)
        #expect(try store.hasToken(kind: .bot) == false)
    }

    @Test func audienceChoicesAndMemberIDParsingRoundTrip() {
        var form = ProfileForm(DoriProfile(id: "work", name: "Geonhee", workingDirectory: "~"))
        form.attachSlack()
        var state = SlackProfileEditorState(slack: form.slack)
        #expect(SlackProfileEditorState.audienceChoice(for: form.slack!.whoCanAsk) == .members)

        state.selectedMemberIDsText = " U01ABC, W02DEF \n U03GHI "
        form.slack?.whoCanAsk = state.audience(for: .selectedPeople)
        #expect(form.slack?.whoCanAsk == .selectedPeople(["U01ABC", "W02DEF", "U03GHI"]))

        let reloadedState = SlackProfileEditorState(slack: form.slack)
        #expect(reloadedState.selectedMemberIDsText == "U01ABC, W02DEF, U03GHI")
    }

    @Test func copyManifestReflectsAppNameAndOwnerScope() throws {
        var settings = SlackSettings(appName: "Godori", ownerName: "Geonhee")
        var state = SlackProfileEditorState(slack: settings)
        var copied = ""
        state.copyManifest(for: settings) { text in
            copied = text
            return true
        }
        #expect(state.manifestIsError == false)
        #expect(state.manifestStatus == "App manifest copied.")
        #expect(copied.contains("\"Godori\""))
        #expect(!copied.contains("\"user\""))

        settings.sendAsOwner = true
        state.copyManifest(for: settings) { text in
            copied = text
            return true
        }
        #expect(copied.contains("\"user\""))

        settings.appName = "   "
        state.copyManifest(for: settings) { _ in true }
        #expect(state.manifestIsError == true)
    }

    @Test func checkConnectionShowsWorkspaceAppAndBotAndPreservesUncommittedEdits() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = DockPaths(root: root)
        let store = SettingsStore(paths: paths, locations: ProfileLocations(homeDirectory: root.path))

        let saved = DoriProfile(
            id: "work", name: "Work", workingDirectory: "~/work",
            slack: SlackSettings(appName: "SavedApp", ownerName: "Geonhee")
        )
        try store.add(saved)

        var form = ProfileForm(saved)
        form.slack?.appName = "DraftApp"
        form.slack?.allowWorkRequests = false

        var state = SlackProfileEditorState(slack: form.slack, savedProfileId: saved.id)
        let transport = MockSlackTransport()
        let api = SlackAPI(transport: transport)

        // Missing bot token fails cleanly before network
        let gen1 = state.beginConnectionCheck()
        let missingResult: Result<(summary: String, verified: DoriProfile?), Error>
        do {
            missingResult = .success(try await SlackProfileEditorState.performConnectionCheck(
                draftProfile: form.profile, paths: paths, api: api
            ))
        } catch {
            missingResult = .failure(error)
        }
        #expect(state.finishConnectionCheck(generation: gen1, result: missingResult, form: &form) == false)
        #expect(state.connectionIsError == true)
        #expect(state.connectionResult.contains("bot token"))

        // Save valid tokens for the saved profile being edited
        state.botToken.input = "xoxb-valid"
        #expect(state.saveToken(\.botToken, paths: paths) == true)
        state.appToken.input = "xapp-valid"
        #expect(state.saveToken(\.appToken, paths: paths) == true)

        let gen2 = state.beginConnectionCheck()
        let checkOutcome = try await SlackProfileEditorState.performConnectionCheck(
            draftProfile: form.profile, paths: paths, api: api
        )
        #expect(state.finishConnectionCheck(generation: gen2, result: .success(checkOutcome), form: &form) == true)
        #expect(state.connectionIsError == false)
        #expect(state.connectionResult.contains("Team: Acme (T01)"))
        #expect(state.connectionResult.contains("App: DraftApp (A01)"))
        #expect(state.connectionResult.contains("Bot: godori (U01)"))
        #expect(!state.connectionResult.contains("xoxb-"))
        #expect(!state.connectionResult.contains("xapp-"))

        // Verified identity is synced into the form only; it reaches disk when the user saves the profile
        #expect(form.slack?.teamId == "T01")
        #expect(form.slack?.appId == "A01")
        #expect(form.slack?.botUserId == "U01")
        #expect(form.slack?.appName == "DraftApp")
        #expect(try store.load().profiles == [saved])
    }

    /// B1: a check that is still pending when the user saves must not restore the old settings on dismissal.
    @Test func pendingConnectionCheckNeverOverwritesSettingsSavedMeanwhile() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = savedWorkProfile()
        try store.add(saved)
        try SlackCredentialStore(paths: paths, profileId: saved.id).save(kind: .bot, token: "xoxb-valid")

        var form = ProfileForm(saved)
        let transport = GatedSlackTransport()
        let api = SlackAPI(transport: transport)
        let draft = form.profile
        let check = Task {
            defer { transport.finishArrivals() }
            return try await SlackProfileEditorState.performConnectionCheck(draftProfile: draft, paths: paths, api: api)
        }
        var arrivals = transport.arrivals.makeAsyncIterator()
        #expect(await arrivals.next() != nil, "the check must reach Slack before the user saves")

        // The user disables work requests and saves while the check waits on Slack; dismissal cancels it.
        form.slack?.allowWorkRequests = false
        try store.update(form.profile)
        check.cancel()
        await transport.release()
        _ = await check.result

        #expect(try store.load().profiles.first?.slack?.allowWorkRequests == false)
        #expect(try store.load().profiles == [form.profile])
    }

    /// B2: the Add Profile sheet must never read, replace or remove another profile's stored tokens.
    @Test func addProfileTokenControlsNeverTouchAnExistingProfile() throws {
        let (root, paths, _) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let work = SlackCredentialStore(paths: paths, profileId: "work")
        try work.save(kind: .bot, token: "xoxb-work")

        var form = ProfileForm()
        form.id = "personal"
        form.attachSlack()
        var state = SlackProfileEditorState(slack: form.slack, savedProfileId: nil)
        state.botToken.input = "xoxb-personal"
        form.id = "work"
        state.refreshTokens(paths: paths)
        #expect(state.botToken.stored == nil)

        #expect(state.saveToken(\.botToken, paths: paths) == false)
        #expect(state.botToken.isError == true)
        #expect(state.removeToken(\.botToken, paths: paths) == false)
        #expect(try work.load(kind: .bot) == "xoxb-work")
        #expect(try SlackCredentialStore(paths: paths, profileId: "personal").hasToken(kind: .bot) == false)

        var editingWork = SlackProfileEditorState(slack: form.slack, savedProfileId: "work")
        editingWork.refreshTokens(paths: paths)
        #expect(editingWork.botToken.stored == true)
    }

    /// B3: Check connection must not write the draft to settings.json, during or after the check.
    @Test func checkConnectionNeverWritesTheDraftToSettings() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = savedWorkProfile()
        try store.add(saved)
        try SlackCredentialStore(paths: paths, profileId: saved.id).save(kind: .bot, token: "xoxb-valid")
        let before = try store.load()

        var form = ProfileForm(saved)
        form.name = "NeverSaved"
        form.configPath = "~/fixed.json"
        form.slack?.allowWorkRequests = false
        var state = SlackProfileEditorState(slack: form.slack, savedProfileId: saved.id)
        let transport = ObservingSlackTransport(store: store)

        let generation = state.beginConnectionCheck()
        let outcome = try await SlackProfileEditorState.performConnectionCheck(
            draftProfile: form.profile, paths: paths, api: SlackAPI(transport: transport)
        )
        #expect(state.finishConnectionCheck(generation: generation, result: .success(outcome), form: &form) == true)

        let observed = await transport.observed
        #expect(!observed.isEmpty)
        #expect(observed.allSatisfy { $0 == before })
        #expect(try store.load() == before)
        #expect(form.name == "NeverSaved")
        #expect(form.slack?.allowWorkRequests == false)
        #expect(form.slack?.teamId == "T01")
        #expect(form.slack?.botUserId == "U01")
    }
}
