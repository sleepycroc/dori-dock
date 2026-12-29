import Darwin
import DoriDockCore
@testable import DoriDockApp
import Foundation
import Testing

private actor MockSlackTransport: SlackTransport {
    var missingGroupScope = false

    func setMissingGroupScope(_ missing: Bool) {
        missingGroupScope = missing
    }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
        let path = request.url?.path ?? ""
        if auth != "Bearer xoxb-valid" && auth != "Bearer xapp-valid" && auth != "Bearer xoxp-valid" {
            return slackResponse(#"{"ok":false,"error":"invalid_auth"}"#, for: request)
        }
        if path.hasSuffix("/users.info") {
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let userId = query.first(where: { $0.name == "user" })?.value ?? ""
            let body = switch userId {
            case "UOWNER":
                #"{"ok":true,"user":{"id":"UOWNER","team_id":"T01","deleted":false,"is_bot":false,"real_name":"Geonhee Lee","profile":{"display_name":"Geonhee"}}}"#
            case "UAAA":
                #"{"ok":true,"user":{"id":"UAAA","team_id":"T01","deleted":false,"is_bot":false,"real_name":"Alice Kim","profile":{"display_name":"Alice"}}}"#
            case "UBBB":
                #"{"ok":true,"user":{"id":"UBBB","team_id":"T01","deleted":false,"is_bot":false,"real_name":"Bob Park","profile":{"display_name":"Bob"}}}"#
            case "UCCC":
                #"{"ok":true,"user":{"id":"UCCC","team_id":"T01","deleted":false,"is_bot":false,"real_name":"Carol Choi","profile":{"display_name":"Carol"}}}"#
            case "UBOT":
                #"{"ok":true,"user":{"id":"UBOT","team_id":"T01","deleted":false,"is_bot":true,"real_name":"Some Bot"}}"#
            default:
                #"{"ok":false,"error":"user_not_found"}"#
            }
            return slackResponse(body, for: request)
        }
        if path.hasSuffix("/users.conversations") {
            let body = """
            {"ok":true,"channels":[
              {"id":"C01DEV","name":"dev","is_member":true,"is_im":false,"is_mpim":false},
              {"id":"G02OPS","name":"ops-private","is_member":true,"is_im":false,"is_mpim":false},
              {"id":"D03DM","is_member":true,"is_im":true,"is_mpim":false}
            ]}
            """
            return slackResponse(body, for: request)
        }
        if path.hasSuffix("/usergroups.list") {
            if missingGroupScope {
                return slackResponse(#"{"ok":false,"error":"missing_scope"}"#, for: request)
            }
            let body = """
            {"ok":true,"usergroups":[
              {"id":"S01DEVS","name":"Developers","handle":"devs","users":["UOWNER","UAAA","U02"]},
              {"id":"S02PLATFORM","name":"Platform","handle":"platform","users":["UOWNER"]},
              {"id":"S03SALES","name":"Sales","handle":"sales","users":["U99"]},
              {"id":"S09BOB","name":"Bob Team","handle":"bob-team","users":["UBBB"]}
            ]}
            """
            return slackResponse(body, for: request)
        }
        let body = switch auth {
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

private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock()
        value = newValue
        lock.unlock()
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

    @Test func audienceChoicesAndMemberIDParsingRoundTrip() throws {
        var form = ProfileForm(DoriProfile(id: "work", name: "Geonhee", workingDirectory: "~"))
        form.attachSlack()
        var state = SlackProfileEditorState(slack: form.slack)
        let attached = try #require(form.slack)
        #expect(SlackProfileEditorState.audienceChoice(for: attached.whoCanAsk) == .everyone)
        #expect(SlackProfileEditorState.audienceChoice(for: state.audience(for: .members)) == .members)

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

    @Test func ownerMentionDefaultsStartOffAndUnlinked() {
        var form = ProfileForm(DoriProfile(id: "work", name: "Work", workingDirectory: "~"))
        form.attachSlack()
        let mention = form.slack!.ownerMention
        let state = SlackProfileEditorState(slack: form.slack)

        #expect(mention.enabled == false)
        #expect(mention.ownerUserId == nil)
        #expect(mention.ownerUserName == nil)
        #expect(mention.channels == .allInvited)
        let mode = form.slack?.ownerMode
        #expect(mode?.channelReplyModes == [:])
        #expect(mention.groups.here == false)
        #expect(mention.groups.channel == false)
        #expect(mention.groups.userGroups.isEmpty)
        #expect(mode?.replyMode == .notifyOnly)
        #expect(mode?.lookup == .lookUp)
        #expect(mode?.handoff == .firstAnalysis)
        #expect(mode?.draftNeedsOwnerOK == true)
        #expect(mode?.stayOutWhenOwnerReplied == true)
        #expect(mode?.answerOnceWhenBothMentioned == true)
        #expect(mode?.does == "")
        #expect(state.ownerMention.isLinked(mention) == false)
        #expect(state.ownerMention.canLink(mention) == false)
    }

    @Test func findMemberRequiresSavedCheckedProfileAndStoresOwnerOnlyAfterLink() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        let api = SlackAPI(transport: MockSlackTransport())

        // Unsaved profile fails with clear message before touching Slack.
        await #expect(throws: Error.self) {
            _ = try await SlackOwnerMentionEditorState.performMemberLookup(
                memberID: "UOWNER", savedProfileId: nil, paths: paths, api: api
            )
        }

        // Saved profile without checked connection fails with clear message.
        var saved = savedWorkProfile()
        try store.add(saved)
        try SlackCredentialStore(paths: paths, profileId: saved.id).save(kind: .bot, token: "xoxb-valid")
        do {
            _ = try await SlackOwnerMentionEditorState.performMemberLookup(
                memberID: "UOWNER", savedProfileId: saved.id, paths: paths, api: api
            )
            Issue.record("Expected check connection prerequisite error")
        } catch {
            #expect(error.localizedDescription == SlackOwnerMentionEditorState.checkConnectionFirstMessage)
        }

        // Bind workspace and bot ID on the saved profile.
        saved.slack?.teamId = "T01"
        saved.slack?.appId = "A01"
        saved.slack?.botUserId = "U01"
        try store.update(saved)

        var form = ProfileForm(saved)
        var state = SlackOwnerMentionEditorState(ownerMention: form.slack!.ownerMention)
        state.updateMemberIDInput("UOWNER")

        let gen = state.beginMemberLookup()
        let found = try await SlackOwnerMentionEditorState.performMemberLookup(
            memberID: state.memberIDInput, savedProfileId: saved.id, paths: paths, api: api
        )
        #expect(state.finishMemberLookup(generation: gen, result: .success(found)) == true)
        #expect(state.foundMember?.id == "UOWNER")
        #expect(state.foundMember?.label == "Geonhee")
        #expect(state.memberLookupMessage.contains("Geonhee"))

        // Finding never automatically links into the form or settings.json.
        #expect(form.slack?.ownerMention.ownerUserId == nil)
        #expect(form.slack?.ownerMention.ownerUserName == nil)
        #expect(try store.load().profiles.first?.slack?.ownerMention.ownerUserId == nil)
        #expect(state.canLink(form.slack!.ownerMention) == true)

        // Clicking Link stores ownerUserId and ownerUserName in the form.
        #expect(state.linkFoundMember(into: &form) == true)
        #expect(form.slack?.ownerMention.ownerUserId == "UOWNER")
        #expect(form.slack?.ownerMention.ownerUserName == "Geonhee")
        #expect(state.isLinked(form.slack!.ownerMention) == true)
        #expect(state.linkedSummary(form.slack!.ownerMention) == "Linked: Geonhee (UOWNER)")
    }

    @Test func unlinkClearsOwnerIdentityAndDisablesOwnerMentions() {
        var profile = savedWorkProfile()
        profile.slack?.ownerMention.ownerUserId = "UOWNER"
        profile.slack?.ownerMention.ownerUserName = "Geonhee"
        profile.slack?.ownerMention.enabled = true

        var form = ProfileForm(profile)
        var state = SlackOwnerMentionEditorState(ownerMention: form.slack!.ownerMention)
        #expect(state.isLinked(form.slack!.ownerMention) == true)

        state.unlink(from: &form)
        #expect(form.slack?.ownerMention.ownerUserId == nil)
        #expect(form.slack?.ownerMention.ownerUserName == nil)
        #expect(form.slack?.ownerMention.enabled == false)
        #expect(state.isLinked(form.slack!.ownerMention) == false)
        #expect(state.memberIDInput.isEmpty)
    }

    @Test func editingMemberIDOrUnlinkingInvalidatesPendingAndFoundLookups() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var saved = savedWorkProfile()
        saved.slack?.teamId = "T01"
        saved.slack?.botUserId = "U01"
        try store.add(saved)
        try SlackCredentialStore(paths: paths, profileId: saved.id).save(kind: .bot, token: "xoxb-valid")
        let api = SlackAPI(transport: MockSlackTransport())

        var form = ProfileForm(saved)
        var state = SlackOwnerMentionEditorState(ownerMention: form.slack!.ownerMention)

        // Start a lookup for UAAA, edit input to UBBB before UAAA finishes: late completion is ignored and cannot link.
        state.updateMemberIDInput("UAAA")
        let pendingGen = state.beginMemberLookup()
        #expect(state.lookingUpMember == true)
        let alice = try await SlackOwnerMentionEditorState.performMemberLookup(
            memberID: "UAAA", savedProfileId: saved.id, paths: paths, api: api
        )
        state.updateMemberIDInput("UBBB")
        #expect(state.lookingUpMember == false)

        #expect(state.finishMemberLookup(generation: pendingGen, result: .success(alice)) == false)
        #expect(state.foundMember == nil)
        #expect(state.memberLookupMessage.isEmpty)
        #expect(state.canLink(form.slack!.ownerMention) == false)
        #expect(state.linkFoundMember(into: &form) == false)
        #expect(form.slack?.ownerMention.ownerUserId == nil)

        // Complete a valid lookup for UAAA, then change input to UBBB: Link becomes impossible.
        state.updateMemberIDInput("UAAA")
        let validGen = state.beginMemberLookup()
        #expect(state.finishMemberLookup(generation: validGen, result: .success(alice)) == true)
        #expect(state.canLink(form.slack!.ownerMention) == true)

        state.updateMemberIDInput("UBBB")
        #expect(state.foundMember == nil)
        #expect(state.memberLookupMessage.isEmpty)
        #expect(state.canLink(form.slack!.ownerMention) == false)
        #expect(state.linkFoundMember(into: &form) == false)
        #expect(form.slack?.ownerMention.ownerUserId == nil)

        // Link UAAA, start another lookup for UBBB, then click Unlink before it finishes: pending lookup is invalidated.
        state.updateMemberIDInput("UAAA")
        let linkGen = state.beginMemberLookup()
        #expect(state.finishMemberLookup(generation: linkGen, result: .success(alice)) == true)
        #expect(state.linkFoundMember(into: &form) == true)
        #expect(form.slack?.ownerMention.ownerUserId == "UAAA")

        state.updateMemberIDInput("UBBB")
        let unlinkGen = state.beginMemberLookup()
        let bob = try await SlackOwnerMentionEditorState.performMemberLookup(
            memberID: "UBBB", savedProfileId: saved.id, paths: paths, api: api
        )
        state.unlink(from: &form)
        #expect(state.lookingUpMember == false)
        #expect(state.finishMemberLookup(generation: unlinkGen, result: .success(bob)) == false)
        #expect(state.foundMember == nil)
        #expect(state.canLink(form.slack!.ownerMention) == false)
        #expect(state.linkFoundMember(into: &form) == false)
    }

    @Test func channelSelectionAndPerChannelReplyOverridesMapIntoOwnerMention() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var saved = savedWorkProfile()
        saved.slack?.teamId = "T01"
        saved.slack?.botUserId = "U01"
        try store.add(saved)
        try SlackCredentialStore(paths: paths, profileId: saved.id).save(kind: .bot, token: "xoxb-valid")

        var form = ProfileForm(saved)
        var state = SlackOwnerMentionEditorState(ownerMention: form.slack!.ownerMention)
        let gen = state.beginChannelsLoad()
        let channels = try await SlackOwnerMentionEditorState.performLoadChannels(
            savedProfileId: saved.id, paths: paths, api: SlackAPI(transport: MockSlackTransport())
        )
        #expect(state.finishChannelsLoad(generation: gen, result: .success(channels)) == true)
        #expect(state.channelRows(for: form.slack!.ownerMention).map(\.id) == ["C01DEV", "G02OPS"])
        #expect(state.channelRows(for: form.slack!.ownerMention).map(\.label) == ["#dev", "#ops-private"])

        state.setChannelFilterChoice(.selected, into: &form)
        #expect(form.slack?.ownerMention.channels == .selected([]))

        state.setChannelSelected(true, channelId: "C01DEV", into: &form)
        state.setChannelSelected(true, channelId: "G02OPS", into: &form)
        state.setChannelSelected(false, channelId: "C01DEV", into: &form)
        #expect(form.slack?.ownerMention.channels == .selected(["G02OPS"]))

        state.setChannelReplyOverride(.answerAndNotify, channelId: "C01DEV", into: &form)
        state.setChannelReplyOverride(.notifyOnly, channelId: "G02OPS", into: &form)
        #expect(form.slack?.ownerMode.channelReplyModes == [
            "C01DEV": .answerAndNotify,
            "G02OPS": .notifyOnly,
        ])

        state.setChannelReplyOverride(.default, channelId: "C01DEV", into: &form)
        #expect(form.slack?.ownerMode.channelReplyModes == ["G02OPS": .notifyOnly])

        state.setChannelFilterChoice(.allInvited, into: &form)
        #expect(form.slack?.ownerMention.channels == .allInvited)
    }

    @Test func userGroupLoadTogglesAndMissingScopeMessagePreserveExactText() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var saved = savedWorkProfile()
        saved.slack?.teamId = "T01"
        saved.slack?.botUserId = "U01"
        saved.slack?.ownerMention.ownerUserId = "UOWNER"
        try store.add(saved)
        try SlackCredentialStore(paths: paths, profileId: saved.id).save(kind: .bot, token: "xoxb-valid")

        let transport = MockSlackTransport()
        let api = SlackAPI(transport: transport)
        var form = ProfileForm(saved)
        var state = SlackOwnerMentionEditorState(ownerMention: form.slack!.ownerMention)

        let gen1 = state.beginGroupsLoad()
        let groups = try await SlackOwnerMentionEditorState.performLoadUserGroups(
            linkedMemberID: form.slack?.ownerMention.ownerUserId,
            savedProfileId: saved.id,
            paths: paths,
            api: api
        )
        #expect(state.finishGroupsLoad(generation: gen1, result: .success(groups)) == true)
        #expect(state.groupRows(for: form.slack!.ownerMention).map(\.id) == ["S01DEVS", "S02PLATFORM"])

        state.setGroupSelected(true, groupId: "S01DEVS", into: &form)
        state.setGroupSelected(true, groupId: "S02PLATFORM", into: &form)
        state.setGroupSelected(false, groupId: "S01DEVS", into: &form)
        #expect(form.slack?.ownerMention.groups.userGroups == ["S02PLATFORM"])

        // When usergroups:read scope is missing, display the missing_scope message as-is.
        await transport.setMissingGroupScope(true)
        let gen2 = state.beginGroupsLoad()
        let missingResult: Result<[SlackUserGroup], Error>
        do {
            missingResult = .success(try await SlackOwnerMentionEditorState.performLoadUserGroups(
                linkedMemberID: form.slack?.ownerMention.ownerUserId,
                savedProfileId: saved.id,
                paths: paths,
                api: api
            ))
        } catch {
            missingResult = .failure(error)
        }
        #expect(state.finishGroupsLoad(generation: gen2, result: missingResult) == false)
        #expect(state.groupsIsError == true)
        #expect(state.groupsMessage == "Slack missing_scope: apply the updated manifest with usergroups:read and reinstall the app.")
    }

    @Test func unlinkingOrLinkingDifferentMemberResetsGroupStateAndSelectedGroups() async throws {
        let (root, paths, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var profile = savedWorkProfile()
        profile.slack?.teamId = "T01"
        profile.slack?.botUserId = "U01"
        profile.slack?.ownerMention.ownerUserId = "UAAA"
        profile.slack?.ownerMention.ownerUserName = "Alice"
        profile.slack?.ownerMention.groups.here = true
        profile.slack?.ownerMention.groups.channel = true
        try store.add(profile)
        try SlackCredentialStore(paths: paths, profileId: profile.id).save(kind: .bot, token: "xoxb-valid")
        let api = SlackAPI(transport: MockSlackTransport())

        var form = ProfileForm(profile)
        var state = SlackOwnerMentionEditorState(ownerMention: form.slack!.ownerMention)

        // Load groups for UAAA and select S01DEVS.
        let genA = state.beginGroupsLoad()
        let aliceGroups = try await SlackOwnerMentionEditorState.performLoadUserGroups(
            linkedMemberID: "UAAA", savedProfileId: profile.id, paths: paths, api: api
        )
        #expect(state.finishGroupsLoad(generation: genA, result: .success(aliceGroups)) == true)
        state.setGroupSelected(true, groupId: "S01DEVS", into: &form)
        #expect(form.slack?.ownerMention.groups.userGroups == ["S01DEVS"])
        #expect(state.groupRows(for: form.slack!.ownerMention).map(\.id) == ["S01DEVS"])

        // Start a fresh group load for UAAA, then directly find and link a different member UBBB while it is pending.
        let pendingAliceLoad = state.beginGroupsLoad()
        #expect(state.loadingGroups == true)
        state.updateMemberIDInput("UBBB")
        let findBob = state.beginMemberLookup()
        let bob = try await SlackOwnerMentionEditorState.performMemberLookup(
            memberID: "UBBB", savedProfileId: profile.id, paths: paths, api: api
        )
        #expect(state.finishMemberLookup(generation: findBob, result: .success(bob)) == true)
        #expect(state.linkFoundMember(into: &form) == true)

        // Linking a different member clears loadingGroups, loadedGroups, and selected userGroups, while preserving broadcast toggles.
        #expect(form.slack?.ownerMention.ownerUserId == "UBBB")
        #expect(state.loadingGroups == false)
        #expect(state.loadedGroups.isEmpty)
        #expect(form.slack?.ownerMention.groups.userGroups.isEmpty == true)
        #expect(form.slack?.ownerMention.groups.here == true)
        #expect(form.slack?.ownerMention.groups.channel == true)
        #expect(state.groupRows(for: form.slack!.ownerMention).isEmpty)

        // Late group load completion for UAAA is ignored.
        #expect(state.finishGroupsLoad(generation: pendingAliceLoad, result: .success(aliceGroups)) == false)
        #expect(state.loadedGroups.isEmpty)
        #expect(state.groupRows(for: form.slack!.ownerMention).isEmpty)

        // Load groups for UBBB and select S09BOB, start another load, then Unlink before completion.
        let genB = state.beginGroupsLoad()
        let bobGroups = try await SlackOwnerMentionEditorState.performLoadUserGroups(
            linkedMemberID: "UBBB", savedProfileId: profile.id, paths: paths, api: api
        )
        #expect(state.finishGroupsLoad(generation: genB, result: .success(bobGroups)) == true)
        state.setGroupSelected(true, groupId: "S09BOB", into: &form)
        #expect(form.slack?.ownerMention.groups.userGroups == ["S09BOB"])

        let pendingBobLoad = state.beginGroupsLoad()
        #expect(state.loadingGroups == true)
        state.unlink(from: &form)

        // Unlink clears loadingGroups, loadedGroups, groupsMessage, and selected userGroups so relinking is never stuck loading.
        #expect(state.loadingGroups == false)
        #expect(state.loadedGroups.isEmpty)
        #expect(form.slack?.ownerMention.groups.userGroups.isEmpty == true)
        #expect(form.slack?.ownerMention.groups.here == true)
        #expect(state.finishGroupsLoad(generation: pendingBobLoad, result: .success(bobGroups)) == false)
        #expect(state.loadedGroups.isEmpty)

        // Relinking UCCC afterwards starts clean and can load groups immediately.
        state.updateMemberIDInput("UCCC")
        let findCarol = state.beginMemberLookup()
        let carol = try await SlackOwnerMentionEditorState.performMemberLookup(
            memberID: "UCCC", savedProfileId: profile.id, paths: paths, api: api
        )
        #expect(state.finishMemberLookup(generation: findCarol, result: .success(carol)) == true)
        #expect(state.linkFoundMember(into: &form) == true)
        #expect(state.loadingGroups == false)
        #expect(form.slack?.ownerMention.groups.userGroups.isEmpty == true)
        #expect(state.groupRows(for: form.slack!.ownerMention).isEmpty)
    }

    @Test func rulesClampAtTwoThousandCharacters() {
        let exact = String(repeating: "a", count: 2000)
        let over = exact + "extra"
        #expect(SlackOwnerMentionEditorState.clampRules(exact).count == 2000)
        let clamped = SlackOwnerMentionEditorState.clampRules(over)
        #expect(clamped.count == 2000)
        #expect(clamped == exact)
    }

    @Test func externalCliOwnerMentionEditsReloadAndAreNotRevertedWhenSavingOtherFields() throws {
        let (root, _, store) = scratchStore()
        defer { try? FileManager.default.removeItem(at: root) }
        var saved = savedWorkProfile()
        saved.slack?.teamId = "T01"
        saved.slack?.botUserId = "U01"
        saved.slack?.ownerMention.ownerUserId = "UOWNER"
        saved.slack?.ownerMention.ownerUserName = "Geonhee"
        try store.add(saved)

        // User opens ProfileEditor and edits another field (e.g. profile name) without touching ownerMention.
        var form = ProfileForm(saved)
        var baseline = saved.slack!.ownerMention
        form.name = "Work Updated"

        // Meanwhile `dori-dock slack mention` updates ownerMention in settings.json.
        var cliUpdated = saved
        cliUpdated.slack?.ownerMention.enabled = true
        cliUpdated.slack?.ownerMode.replyMode = .answerAndNotify
        cliUpdated.slack?.ownerMode.channelReplyModes = ["C01DEV": .notifyOnly]
        try store.update(cliUpdated)

        // Saving the form preserves the CLI's ownerMention changes alongside the user's name edit.
        try SlackProfileEditorState.saveProfile(
            form: &form,
            baselineOwnerMention: &baseline,
            editing: true,
            store: store
        )
        let persisted = try store.load().profiles.first!
        #expect(persisted.name == "Work Updated")
        #expect(persisted.slack?.ownerMention == cliUpdated.slack?.ownerMention)
        #expect(persisted.slack?.modes == cliUpdated.slack?.modes)

        // When a CLI write holds the data-root exclusive lock and commits an ownerMention change right before
        // saveProfile acquires the lock, the locked save loads the fresh CLI changes and preserves untouched ownerMention,
        // while explicit form edits to ownerMention still win.
        let lockFD = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        #expect(lockFD >= 0)
        defer { if lockFD >= 0 { close(lockFD) } }
        #expect(flock(lockFD, LOCK_EX) == 0)

        let untouchedForm = {
            var copy = ProfileForm(persisted)
            copy.name = "Work Locked Save"
            return copy
        }()
        let untouchedBaseline = persisted.slack!.ownerMention

        let arrivedBox = LockedBox(false)
        let finished = DispatchSemaphore(value: 0)
        let saveOutcome = LockedBox<Result<(ProfileForm, SlackOwnerMention), Error>?>(nil)
        let worker = Thread {
            var localForm = untouchedForm
            var localBaseline = untouchedBaseline
            arrivedBox.set(true)
            let result = Result {
                try SlackProfileEditorState.saveProfile(
                    form: &localForm,
                    baselineOwnerMention: &localBaseline,
                    editing: true,
                    store: store
                )
                return (localForm, localBaseline)
            }
            saveOutcome.set(result)
            finished.signal()
        }
        worker.start()
        // Wait until worker has started and is blocked on flock(LOCK_EX) (flock cannot immediately acquire while lockFD holds LOCK_EX).
        while !arrivedBox.get() {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.001))
        }
        // Verify saveOutcome is still nil while lockFD holds LOCK_EX, proving saveProfile blocks on the data-root lock.
        #expect(saveOutcome.get() == nil)
        var currentSettings = try store.load()
        currentSettings.profiles[0].slack?.ownerMode.does = "CLI edit right before locked save"
        currentSettings.profiles[0].slack?.ownerMode.lookup = .knownContext
        try store.save(currentSettings)
        #expect(saveOutcome.get() == nil)
        #expect(flock(lockFD, LOCK_UN) == 0)

        #expect(finished.wait(timeout: .now() + 5) == .success)
        let (reconciledForm, reconciledBaseline) = try saveOutcome.get()!.get()
        let afterLockedSave = try store.load().profiles.first!
        #expect(afterLockedSave.name == "Work Locked Save")
        #expect(afterLockedSave.slack?.ownerMode.does == "CLI edit right before locked save")
        #expect(afterLockedSave.slack?.ownerMode.lookup == .knownContext)
        #expect(reconciledForm.slack?.ownerMode.does == "CLI edit right before locked save")
        #expect(reconciledBaseline == afterLockedSave.slack?.ownerMention)

        // Modes are not the form's to save: a stale built-in mode in the form never overwrites the saved one.
        var editedForm = ProfileForm(afterLockedSave)
        var editedBaseline = afterLockedSave.slack!.ownerMention
        editedForm.name = "Work Form Wins"
        editedForm.slack?.ownerMode.does = "Form explicit rule"

        var competingSettings = try store.load()
        competingSettings.profiles[0].slack?.ownerMode.does = "Background CLI rule"
        try store.save(competingSettings)

        try SlackProfileEditorState.saveProfile(
            form: &editedForm,
            baselineOwnerMention: &editedBaseline,
            editing: true,
            store: store
        )
        let afterFormWins = try store.load().profiles.first!
        #expect(afterFormWins.name == "Work Form Wins")
        #expect(afterFormWins.slack?.ownerMode.does == "Background CLI rule")

        // Live reconciliation updates an untouched ownerMention while open, and the form always shows saved modes.
        var secondForm = ProfileForm(saved)
        var secondState = SlackOwnerMentionEditorState(ownerMention: saved.slack!.ownerMention)
        #expect(secondState.reconcileExternalOwnerMention(saved: cliUpdated, into: &secondForm) == true)
        #expect(secondForm.slack?.ownerMention == cliUpdated.slack?.ownerMention)
        #expect(secondForm.slack?.ownerMode == cliUpdated.slack?.ownerMode)

        secondForm.slack?.ownerMode.does = "Edited in UI"
        var secondCliUpdate = cliUpdated
        secondCliUpdate.slack?.ownerMode.lookup = .knownContext
        #expect(secondState.reconcileExternalOwnerMention(saved: secondCliUpdate, into: &secondForm) == false)
        #expect(secondForm.slack?.ownerMode == secondCliUpdate.slack?.ownerMode)
    }
}
