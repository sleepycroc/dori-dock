import DoriDockCore
@testable import DoriDockApp
import Foundation
import Testing

private actor MockSlackTransport: SlackTransport {
    private var responses: [String: String] = [:]

    func setResponse(for token: String, body: String) {
        responses["Bearer " + token] = body
    }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = request.url ?? URL(string: "https://slack.com/api/auth.test")!
        let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let body: String
        if let custom = responses[auth] {
            body = custom
        } else {
            switch auth {
            case "Bearer xoxb-valid":
                body = #"{"ok":true,"team":"Acme","team_id":"T01","user_id":"U01","api_app_id":"A01","user":"godori"}"#
            case "Bearer xapp-valid":
                body = #"{"ok":true,"api_app_id":"A01"}"#
            case "Bearer xoxp-valid":
                body = #"{"ok":true,"team_id":"T01","user_id":"UOWNER","app_id":"A01"}"#
            default:
                body = #"{"ok":false,"error":"invalid_auth"}"#
            }
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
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

        var state = SlackProfileEditorState(slack: form.slack)
        let transport = MockSlackTransport()
        let api = SlackAPI(transport: transport)

        // Missing bot token fails cleanly before network
        let gen1 = state.beginConnectionCheck()
        let missingResult: Result<(summary: String, reloaded: DoriProfile?), Error>
        do {
            missingResult = .success(try await SlackProfileEditorState.performConnectionCheck(
                draftProfile: form.profile, originalProfile: saved, store: store, paths: paths, api: api
            ))
        } catch {
            missingResult = .failure(error)
        }
        #expect(state.finishConnectionCheck(generation: gen1, result: missingResult, form: &form) == false)
        #expect(state.connectionIsError == true)
        #expect(state.connectionResult.contains("bot token"))

        // Save valid tokens via draft
        state.botToken.input = "xoxb-valid"
        #expect(state.botToken.save(profileId: "work", paths: paths) == true)
        state.appToken.input = "xapp-valid"
        #expect(state.appToken.save(profileId: "work", paths: paths) == true)

        let gen2 = state.beginConnectionCheck()
        let checkOutcome = try await SlackProfileEditorState.performConnectionCheck(
            draftProfile: form.profile, originalProfile: saved, store: store, paths: paths, api: api
        )
        #expect(state.finishConnectionCheck(generation: gen2, result: .success(checkOutcome), form: &form) == true)
        #expect(state.connectionIsError == false)
        #expect(state.connectionResult.contains("Team: Acme (T01)"))
        #expect(state.connectionResult.contains("App: DraftApp (A01)"))
        #expect(state.connectionResult.contains("Bot: godori (U01)"))
        #expect(!state.connectionResult.contains("xoxb-"))
        #expect(!state.connectionResult.contains("xapp-"))

        // Verified identity is synced into form, while uncommitted draft edits were NOT committed to disk yet
        #expect(form.slack?.teamId == "T01")
        #expect(form.slack?.appId == "A01")
        #expect(form.slack?.botUserId == "U01")
        let onDisk = try #require(store.load().profiles.first)
        #expect(onDisk.slack?.appName == "SavedApp")
        #expect(onDisk.slack?.allowWorkRequests == true)
        #expect(onDisk.slack?.teamId == "T01")

        // Also verify Add Profile mode cleans up temporary profile entry after check
        var newForm = ProfileForm()
        newForm.id = "personal"
        newForm.name = "Personal"
        newForm.workingDirectory = "~/personal"
        newForm.configPath = "~/personal.json"
        newForm.stateDirOverride = "~/personal-state"
        newForm.attachSlack()
        var newState = SlackProfileEditorState(slack: newForm.slack)
        newState.botToken.input = "xoxb-personal"
        #expect(newState.botToken.save(profileId: "personal", paths: paths) == true)
        await transport.setResponse(
            for: "xoxb-personal",
            body: #"{"ok":true,"team":"Home","team_id":"T02","user_id":"U02","api_app_id":"A02","user":"dori"}"#
        )
        let gen3 = newState.beginConnectionCheck()
        let addOutcome = try await SlackProfileEditorState.performConnectionCheck(
            draftProfile: newForm.profile, originalProfile: nil, store: store, paths: paths, api: api
        )
        #expect(newState.finishConnectionCheck(generation: gen3, result: .success(addOutcome), form: &newForm) == true)
        #expect(newForm.slack?.teamId == "T02")
        #expect(newForm.slack?.appId == "A02")
        #expect(try store.load().profiles.map(\.id) == ["work"])
    }
}
