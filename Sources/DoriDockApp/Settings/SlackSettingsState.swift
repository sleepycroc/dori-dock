import AppKit
import DoriDockCore
import Foundation

enum SlackAudienceChoice: String, CaseIterable, Sendable {
    case everyone
    case members
    case membersAndGuests
    case selectedPeople
}

enum SlackChannelFilterChoice: String, CaseIterable, Sendable {
    case allInvited
    case selected
}

enum SlackChannelReplyOverride: String, CaseIterable, Sendable {
    case `default`
    case notifyOnly
    case answerAndNotify

    init(_ mode: SlackOwnerReplyMode?) {
        switch mode {
        case nil: self = .default
        case .notifyOnly: self = .notifyOnly
        case .answerAndNotify: self = .answerAndNotify
        }
    }

    var replyMode: SlackOwnerReplyMode? {
        switch self {
        case .default: nil
        case .notifyOnly: .notifyOnly
        case .answerAndNotify: .answerAndNotify
        }
    }
}

struct SlackChannelRowItem: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
}

struct SlackGroupRowItem: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
}

struct SlackOwnerMentionEditorState: Equatable {
    static let maxRulesLength = 2000
    static let saveProfileFirstMessage = "Save the profile and check the Slack connection before looking up Slack directory entries."
    static let checkConnectionFirstMessage = "Click Check connection and save the profile before looking up Slack directory entries."
    static let linkAccountFirstForGroupsMessage = "Link your Slack account first before loading your user groups."

    var baselineOwnerMention: SlackOwnerMention
    var memberIDInput = ""
    var foundMember: SlackMember?
    var lookingUpMember = false
    var memberLookupMessage = ""
    var memberLookupIsError = false

    var loadedChannels: [SlackInvitedChannel] = []
    var loadingChannels = false
    var channelsMessage = ""
    var channelsIsError = false
    private var retainedSelectedChannelIDs: [String] = []

    var loadedGroups: [SlackUserGroup] = []
    var loadingGroups = false
    var groupsMessage = ""
    var groupsIsError = false

    private var memberLookupGeneration = 0
    private var channelsLoadGeneration = 0
    private var groupsLoadGeneration = 0

    init(ownerMention: SlackOwnerMention = SlackOwnerMention()) {
        baselineOwnerMention = ownerMention
        memberIDInput = ownerMention.ownerUserId ?? ""
        if case .selected(let ids) = ownerMention.channels {
            retainedSelectedChannelIDs = ids
        }
    }

    mutating func cancelTasks() {
        memberLookupGeneration += 1
        channelsLoadGeneration += 1
        groupsLoadGeneration += 1
        lookingUpMember = false
        loadingChannels = false
        loadingGroups = false
    }

    static func clampRules(_ text: String) -> String {
        if text.count <= maxRulesLength { return text }
        return String(text.prefix(maxRulesLength))
    }

    func isLinked(_ mention: SlackOwnerMention) -> Bool {
        guard let id = mention.ownerUserId, !id.isEmpty else { return false }
        return true
    }

    func linkedSummary(_ mention: SlackOwnerMention) -> String? {
        guard let id = mention.ownerUserId, !id.isEmpty else { return nil }
        if let name = mention.ownerUserName, !name.isEmpty, name != id {
            return "Linked: \(name) (\(id))"
        }
        return "Linked: \(id)"
    }

    func canLink(_ mention: SlackOwnerMention) -> Bool {
        guard let found = foundMember,
              found.id == memberIDInput.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return mention.ownerUserId != found.id || mention.ownerUserName != found.label
    }

    mutating func updateMemberIDInput(_ input: String) {
        let previousTrimmed = memberIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextTrimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        memberIDInput = input
        if nextTrimmed != previousTrimmed {
            memberLookupGeneration += 1
            lookingUpMember = false
            foundMember = nil
            memberLookupMessage = ""
            memberLookupIsError = false
        }
    }

    mutating func beginMemberLookup() -> Int {
        memberLookupGeneration += 1
        lookingUpMember = true
        foundMember = nil
        memberLookupMessage = ""
        memberLookupIsError = false
        return memberLookupGeneration
    }

    @discardableResult
    mutating func finishMemberLookup(generation: Int, result: Result<SlackMember, Error>) -> Bool {
        guard generation == memberLookupGeneration else { return false }
        lookingUpMember = false
        switch result {
        case .success(let member):
            guard member.id == memberIDInput.trimmingCharacters(in: .whitespacesAndNewlines) else {
                foundMember = nil
                memberLookupMessage = ""
                memberLookupIsError = false
                return false
            }
            foundMember = member
            memberLookupMessage = "Found \(member.label) (\(member.id)). Click Link to connect this account."
            memberLookupIsError = false
            return true
        case .failure(let error):
            foundMember = nil
            memberLookupMessage = SlackProfileEditorState.formatConnectionFailure(error)
            memberLookupIsError = true
            return false
        }
    }

    private mutating func resetMemberGroups(in form: inout ProfileForm) {
        groupsLoadGeneration += 1
        loadingGroups = false
        loadedGroups = []
        groupsMessage = ""
        groupsIsError = false
        form.slack?.ownerMention.groups.userGroups = []
    }

    @discardableResult
    mutating func linkFoundMember(into form: inout ProfileForm) -> Bool {
        guard let member = foundMember,
              member.id == memberIDInput.trimmingCharacters(in: .whitespacesAndNewlines),
              form.slack != nil else {
            return false
        }
        let previousOwnerID = form.slack?.ownerMention.ownerUserId
        form.slack?.ownerMention.ownerUserId = member.id
        form.slack?.ownerMention.ownerUserName = member.label
        if previousOwnerID != member.id {
            resetMemberGroups(in: &form)
        }
        memberIDInput = member.id
        memberLookupMessage = ""
        memberLookupIsError = false
        return true
    }

    mutating func unlink(from form: inout ProfileForm) {
        memberLookupGeneration += 1
        lookingUpMember = false
        form.slack?.ownerMention.ownerUserId = nil
        form.slack?.ownerMention.ownerUserName = nil
        form.slack?.ownerMention.enabled = false
        foundMember = nil
        memberIDInput = ""
        memberLookupMessage = ""
        memberLookupIsError = false
        resetMemberGroups(in: &form)
    }

    static func channelFilterChoice(for filter: SlackChannelFilter) -> SlackChannelFilterChoice {
        switch filter {
        case .allInvited: .allInvited
        case .selected: .selected
        }
    }

    mutating func setChannelFilterChoice(_ choice: SlackChannelFilterChoice, into form: inout ProfileForm) {
        guard let current = form.slack?.ownerMention.channels else { return }
        switch choice {
        case .allInvited:
            if case .selected(let ids) = current {
                retainedSelectedChannelIDs = ids
            }
            form.slack?.ownerMention.channels = .allInvited
        case .selected:
            if case .selected = current { return }
            form.slack?.ownerMention.channels = .selected(retainedSelectedChannelIDs)
        }
    }

    func isChannelSelected(_ channelId: String, in mention: SlackOwnerMention) -> Bool {
        guard case .selected(let ids) = mention.channels else { return false }
        return ids.contains(channelId)
    }

    mutating func setChannelSelected(_ selected: Bool, channelId: String, into form: inout ProfileForm) {
        var ids: [String]
        if case .selected(let current) = form.slack?.ownerMention.channels {
            ids = current
        } else {
            ids = retainedSelectedChannelIDs
        }
        if selected {
            if !ids.contains(channelId) { ids.append(channelId) }
        } else {
            ids.removeAll { $0 == channelId }
        }
        retainedSelectedChannelIDs = ids
        form.slack?.ownerMention.channels = .selected(ids)
    }

    func channelReplyOverride(for channelId: String, in mode: SlackMode) -> SlackChannelReplyOverride {
        SlackChannelReplyOverride(mode.channelReplyModes?[channelId])
    }

    func setChannelReplyOverride(
        _ overrideChoice: SlackChannelReplyOverride,
        channelId: String,
        into form: inout ProfileForm
    ) {
        var overrides = form.slack?.ownerMode.channelReplyModes ?? [:]
        overrides[channelId] = overrideChoice.replyMode
        form.slack?.ownerMode.channelReplyModes = overrides
    }

    func channelRows(for mention: SlackOwnerMention, mode: SlackMode = .ownerDefault) -> [SlackChannelRowItem] {
        var rows: [SlackChannelRowItem] = []
        var seen = Set<String>()
        for channel in loadedChannels where seen.insert(channel.id).inserted {
            let label = channel.name.hasPrefix("#") ? channel.name : "#\(channel.name)"
            rows.append(SlackChannelRowItem(id: channel.id, label: label))
        }
        var extraIDs: [String] = []
        if case .selected(let selected) = mention.channels {
            extraIDs += selected
        }
        extraIDs += (mode.channelReplyModes ?? [:]).keys.sorted()
        for id in extraIDs where seen.insert(id).inserted {
            rows.append(SlackChannelRowItem(id: id, label: id))
        }
        return rows
    }

    mutating func beginChannelsLoad() -> Int {
        channelsLoadGeneration += 1
        loadingChannels = true
        channelsMessage = ""
        channelsIsError = false
        return channelsLoadGeneration
    }

    @discardableResult
    mutating func finishChannelsLoad(generation: Int, result: Result<[SlackInvitedChannel], Error>) -> Bool {
        guard generation == channelsLoadGeneration else { return false }
        loadingChannels = false
        switch result {
        case .success(let channels):
            loadedChannels = channels
            channelsMessage = channels.isEmpty ? "The Slack app is not in any channels yet." : ""
            channelsIsError = false
            return true
        case .failure(let error):
            channelsMessage = SlackProfileEditorState.formatConnectionFailure(error)
            channelsIsError = true
            return false
        }
    }

    func isGroupSelected(_ groupId: String, in mention: SlackOwnerMention) -> Bool {
        mention.groups.userGroups.contains(groupId)
    }

    func setGroupSelected(_ selected: Bool, groupId: String, into form: inout ProfileForm) {
        guard form.slack != nil else { return }
        var ids = form.slack?.ownerMention.groups.userGroups ?? []
        if selected {
            if !ids.contains(groupId) { ids.append(groupId) }
        } else {
            ids.removeAll { $0 == groupId }
        }
        form.slack?.ownerMention.groups.userGroups = ids
    }

    func groupRows(for mention: SlackOwnerMention) -> [SlackGroupRowItem] {
        var rows: [SlackGroupRowItem] = []
        var seen = Set<String>()
        for group in loadedGroups where seen.insert(group.id).inserted {
            let handle = group.handle.hasPrefix("@") ? group.handle : "@\(group.handle)"
            let label = group.name.isEmpty || group.name == group.handle ? handle : "\(handle) (\(group.name))"
            rows.append(SlackGroupRowItem(id: group.id, label: label))
        }
        for id in mention.groups.userGroups where seen.insert(id).inserted {
            rows.append(SlackGroupRowItem(id: id, label: id))
        }
        return rows
    }

    mutating func beginGroupsLoad() -> Int {
        groupsLoadGeneration += 1
        loadingGroups = true
        groupsMessage = ""
        groupsIsError = false
        return groupsLoadGeneration
    }

    @discardableResult
    mutating func finishGroupsLoad(generation: Int, result: Result<[SlackUserGroup], Error>) -> Bool {
        guard generation == groupsLoadGeneration else { return false }
        loadingGroups = false
        switch result {
        case .success(let groups):
            loadedGroups = groups
            groupsMessage = groups.isEmpty ? "No Slack user groups include the linked account." : ""
            groupsIsError = false
            return true
        case .failure(let error):
            groupsMessage = SlackProfileEditorState.formatConnectionFailure(error)
            groupsIsError = true
            return false
        }
    }

    /// Reloads `ownerMention` from the latest saved profile when changed externally (e.g. `dori-dock slack mention`)
    /// while the user has not edited `ownerMention` in the form.
    @discardableResult
    mutating func reconcileExternalOwnerMention(saved: DoriProfile?, into form: inout ProfileForm) -> Bool {
        if let slack = saved?.slack {
            form.adoptSavedModes(from: slack)
            form.adoptSavedBehavior(from: slack)
        }
        guard let latest = saved?.slack?.ownerMention,
              let current = form.slack?.ownerMention else { return false }
        guard latest != baselineOwnerMention else { return false }
        guard current == baselineOwnerMention else { return false }
        let previousOwnerID = current.ownerUserId
        form.slack?.ownerMention = latest
        baselineOwnerMention = latest
        if foundMember == nil {
            memberIDInput = latest.ownerUserId ?? ""
        }
        if case .selected(let ids) = latest.channels {
            retainedSelectedChannelIDs = ids
        }
        if latest.ownerUserId != previousOwnerID {
            groupsLoadGeneration += 1
            loadingGroups = false
            loadedGroups = []
            groupsMessage = ""
            groupsIsError = false
        }
        return true
    }

    private struct DirectoryError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func savedAccount(savedProfileId: String?, paths: DockPaths) throws -> SlackAccount {
        guard let savedProfileId else {
            throw DirectoryError(message: saveProfileFirstMessage)
        }
        let settings = try SettingsStore(paths: paths, locations: ProfileLocations()).load()
        guard let savedProfile = settings.profiles.first(where: { $0.id == savedProfileId }),
              let slack = savedProfile.slack else {
            throw DirectoryError(message: saveProfileFirstMessage)
        }
        guard let teamId = slack.teamId, !teamId.isEmpty,
              let botUserId = slack.botUserId, !botUserId.isEmpty else {
            throw DirectoryError(message: checkConnectionFirstMessage)
        }
        return try SlackAccount(profile: savedProfile, paths: paths)
    }

    static func performMemberLookup(
        memberID: String,
        savedProfileId: String?,
        paths: DockPaths = DockPaths(),
        api: SlackAPI = SlackAPI()
    ) async throws -> SlackMember {
        let trimmed = memberID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DirectoryError(message: "Enter a Slack member ID starting with U or W.")
        }
        let account = try savedAccount(savedProfileId: savedProfileId, paths: paths)
        return try await account.lookupMember(trimmed, api: api)
    }

    static func performLoadChannels(
        savedProfileId: String?,
        paths: DockPaths = DockPaths(),
        api: SlackAPI = SlackAPI()
    ) async throws -> [SlackInvitedChannel] {
        let account = try savedAccount(savedProfileId: savedProfileId, paths: paths)
        return try await account.invitedChannels(api: api)
    }

    static func performLoadUserGroups(
        linkedMemberID: String?,
        savedProfileId: String?,
        paths: DockPaths = DockPaths(),
        api: SlackAPI = SlackAPI()
    ) async throws -> [SlackUserGroup] {
        guard let linkedMemberID, !linkedMemberID.isEmpty else {
            throw DirectoryError(message: linkAccountFirstForGroupsMessage)
        }
        let account = try savedAccount(savedProfileId: savedProfileId, paths: paths)
        return try await account.userGroups(for: linkedMemberID, api: api)
    }
}

struct SlackTokenDraft: Equatable {
    static let saveProfileFirst = "Save the profile first, then add its Slack tokens."

    let kind: SlackCredentialStore.Kind
    var input = ""
    var stored: Bool?
    var message = ""
    var isError = false

    init(kind: SlackCredentialStore.Kind) {
        self.kind = kind
    }

    var title: String {
        switch kind {
        case .bot: "Bot token (xoxb-)"
        case .app: "App-level token (xapp-)"
        case .user: "User token (xoxp-, optional)"
        }
    }

    var placeholder: String {
        switch kind {
        case .bot: "xoxb-…"
        case .app: "xapp-…"
        case .user: "xoxp-…"
        }
    }

    /// `profileId` is the saved profile being edited; nil while adding, so no other profile is inspected.
    mutating func refresh(profileId: String?, paths: DockPaths) {
        guard let profileId else {
            stored = nil
            message = ""
            isError = false
            return
        }
        do {
            stored = try SlackCredentialStore(paths: paths, profileId: profileId).hasToken(kind: kind)
            message = ""
            isError = false
        } catch {
            stored = nil
            message = error.localizedDescription
            isError = true
        }
    }

    mutating func save(profileId: String?, paths: DockPaths) -> Bool {
        guard let profileId else {
            message = Self.saveProfileFirst
            isError = true
            return false
        }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            message = "Enter a token before saving."
            isError = true
            return false
        }
        do {
            try SlackCredentialStore(paths: paths, profileId: profileId).save(kind: kind, token: trimmed)
            input = ""
            stored = true
            message = ""
            isError = false
            return true
        } catch {
            message = error.localizedDescription
            isError = true
            return false
        }
    }

    mutating func remove(profileId: String?, paths: DockPaths) -> Bool {
        guard let profileId else {
            message = Self.saveProfileFirst
            isError = true
            return false
        }
        do {
            try SlackCredentialStore(paths: paths, profileId: profileId).remove(kind: kind)
            input = ""
            stored = false
            message = ""
            isError = false
            return true
        } catch {
            message = error.localizedDescription
            isError = true
            return false
        }
    }
}

struct SlackProfileEditorState: Equatable {
    /// The already saved profile whose credentials this editor manages; nil while adding a profile.
    let savedProfileId: String?
    var botToken = SlackTokenDraft(kind: .bot)
    var appToken = SlackTokenDraft(kind: .app)
    var userToken = SlackTokenDraft(kind: .user)
    var selectedMemberIDsText = ""
    var checkingConnection = false
    var connectionResult = ""
    var connectionIsError = false
    var manifestStatus = ""
    var manifestIsError = false
    var ownerMention: SlackOwnerMentionEditorState
    var modes = SlackModesEditorState()
    var defaultMode: SlackDefaultModeEditorState
    private var checkGeneration = 0

    init(slack: SlackSettings?, savedProfileId: String? = nil) {
        self.savedProfileId = savedProfileId
        self.ownerMention = SlackOwnerMentionEditorState(ownerMention: slack?.ownerMention ?? SlackOwnerMention())
        self.defaultMode = SlackDefaultModeEditorState(slack: slack)
        if case .selectedPeople(let ids) = slack?.whoCanAsk {
            selectedMemberIDsText = ids.joined(separator: ", ")
        }
    }

    /// Saves an edited or added profile while serializing against concurrent `dori-dock slack mention`
    /// writes under the data-root exclusive lock so untouched `ownerMention` settings are preserved. An edited
    /// profile keeps its latest saved blocks, modes, pending mode records, and Default mode behavior fields (capabilities,
    /// whoCanAsk, readScope, sendAsOwner, sharing), which only their own actions write, and never writes the form's
    /// stale copy.
    static func saveProfile(
        form: inout ProfileForm,
        baselineOwnerMention: inout SlackOwnerMention,
        editing: Bool,
        store: SettingsStore
    ) throws {
        if editing {
            var nextForm = form
            var nextBaseline = baselineOwnerMention
            try store.update(id: form.id) { latestSaved in
                var workingForm = nextForm
                workingForm.blocks = latestSaved.blocks
                workingForm.adoptSavedModes(from: latestSaved.slack)
                if let savedSlack = latestSaved.slack {
                    workingForm.adoptSavedBehavior(from: savedSlack)
                }
                var workingBaseline = nextBaseline
                if workingForm.slack != nil,
                   let savedMention = latestSaved.slack?.ownerMention,
                   savedMention != workingBaseline,
                   workingForm.slack?.ownerMention == workingBaseline {
                    workingForm.slack?.ownerMention = savedMention
                    workingBaseline = savedMention
                }
                if let savedMention = latestSaved.slack?.ownerMention {
                    workingForm.adoptSavedOwnerMentionEnabled(savedMention, baseline: &workingBaseline)
                }
                var prepared = workingForm.profile
                prepared.github = latestSaved.github
                nextForm = workingForm
                nextBaseline = workingBaseline
                return prepared
            }
            form = nextForm
            baselineOwnerMention = nextBaseline
        } else {
            try store.add(form.profile)
        }
    }

    static func parseMemberIDs(_ text: String) -> [String] {
        text.split { $0.isWhitespace || $0 == "," }.map(String.init)
    }

    static func audienceChoice(for audience: SlackAudience) -> SlackAudienceChoice {
        switch audience {
        case .everyone: .everyone
        case .members: .members
        case .membersAndGuests: .membersAndGuests
        case .selectedPeople: .selectedPeople
        }
    }

    func audience(for choice: SlackAudienceChoice) -> SlackAudience {
        switch choice {
        case .everyone: .everyone
        case .members: .members
        case .membersAndGuests: .membersAndGuests
        case .selectedPeople: .selectedPeople(Self.parseMemberIDs(selectedMemberIDsText))
        }
    }

    mutating func refreshTokens(paths: DockPaths) {
        botToken.refresh(profileId: savedProfileId, paths: paths)
        appToken.refresh(profileId: savedProfileId, paths: paths)
        userToken.refresh(profileId: savedProfileId, paths: paths)
    }

    mutating func saveToken(_ token: WritableKeyPath<Self, SlackTokenDraft>, paths: DockPaths) -> Bool {
        self[keyPath: token].save(profileId: savedProfileId, paths: paths)
    }

    mutating func removeToken(_ token: WritableKeyPath<Self, SlackTokenDraft>, paths: DockPaths) -> Bool {
        self[keyPath: token].remove(profileId: savedProfileId, paths: paths)
    }

    mutating func syncIdentity(from saved: DoriProfile, into form: inout ProfileForm) {
        guard let verified = saved.slack, var current = form.slack else { return }
        current.teamId = verified.teamId
        current.teamName = verified.teamName
        current.appId = verified.appId
        current.botUserId = verified.botUserId
        form.slack = current
    }

    static func formatConnectionFailure(_ error: Error) -> String {
        if let localized = (error as? LocalizedError)?.errorDescription, !localized.isEmpty {
            return localized
        }
        return "Slack connection check failed."
    }

    mutating func beginConnectionCheck() -> Int {
        checkGeneration += 1
        checkingConnection = true
        connectionResult = ""
        connectionIsError = false
        return checkGeneration
    }

    mutating func cancelConnectionCheck() {
        checkGeneration += 1
        checkingConnection = false
    }

    mutating func finishConnectionCheck(
        generation: Int,
        result: Result<(summary: String, verified: DoriProfile?), Error>,
        form: inout ProfileForm
    ) -> Bool {
        guard generation == checkGeneration else { return false }
        checkingConnection = false
        switch result {
        case .success(let value):
            if let verified = value.verified {
                syncIdentity(from: verified, into: &form)
            }
            connectionResult = value.summary
            connectionIsError = false
            return true
        case .failure(let error):
            connectionResult = Self.formatConnectionFailure(error)
            connectionIsError = true
            return false
        }
    }

    /// Checks the in-memory draft with the profile's own stored tokens without writing settings.json.
    /// SlackAccount binds the verified identity into the settings at its paths, so the check runs in a
    /// private scratch data root holding only the draft and a copy of its tokens, removed afterwards.
    /// The verified identity comes back only for the form, which the user saves explicitly.
    static func performConnectionCheck(
        draftProfile: DoriProfile,
        paths: DockPaths = DockPaths(),
        api: SlackAPI = SlackAPI()
    ) async throws -> (summary: String, verified: DoriProfile?) {
        let credentials = SlackCredentialStore(paths: paths, profileId: draftProfile.id)
        let tokens = try SlackCredentialStore.Kind.allCases.compactMap { kind in
            try credentials.load(kind: kind).map { (kind, $0) }
        }
        guard tokens.contains(where: { $0.0 == .bot }) else {
            throw MissingBotTokenError()
        }

        let scratch = DockPaths(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-slack-check-\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(
            at: scratch.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: scratch.root) }
        let scratchStore = SettingsStore(paths: scratch, locations: ProfileLocations())
        try scratchStore.save(DockSettings(profiles: [draftProfile]))
        let scratchCredentials = SlackCredentialStore(paths: scratch, profileId: draftProfile.id)
        for (kind, token) in tokens {
            try scratchCredentials.save(kind: kind, token: token)
        }

        let summary = try await SlackAccount(profile: draftProfile, paths: scratch).status(api: api)
        let verified = try scratchStore.load().profiles.first(where: { $0.id == draftProfile.id })
        return (summary, verified)
    }

    private struct MissingBotTokenError: LocalizedError {
        var errorDescription: String? {
            "Save a bot token (xoxb-) before checking the connection."
        }
    }

    static func manifestText(for settings: SlackSettings) throws -> String {
        var copy = settings
        let trimmed = copy.appName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw SettingsValidationError.invalidSlackNames
        }
        copy.appName = trimmed
        return try copy.manifest()
    }

    mutating func copyManifest(for settings: SlackSettings, writeClipboard: (String) -> Bool = { text in
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }) {
        do {
            let json = try Self.manifestText(for: settings)
            if writeClipboard(json) {
                manifestStatus = "App manifest copied."
                manifestIsError = false
            } else {
                manifestStatus = "Could not write to the clipboard."
                manifestIsError = true
            }
        } catch {
            manifestStatus = error.localizedDescription
            manifestIsError = true
        }
    }
}
