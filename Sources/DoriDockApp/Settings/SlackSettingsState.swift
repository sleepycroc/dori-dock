import AppKit
import DoriDockCore
import Foundation

enum SlackAudienceChoice: String, CaseIterable, Sendable {
    case members
    case membersAndGuests
    case selectedPeople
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
    private var checkGeneration = 0

    init(slack: SlackSettings?, savedProfileId: String? = nil) {
        self.savedProfileId = savedProfileId
        if case .selectedPeople(let ids) = slack?.whoCanAsk {
            selectedMemberIDsText = ids.joined(separator: ", ")
        }
    }

    static func parseMemberIDs(_ text: String) -> [String] {
        text.split { $0.isWhitespace || $0 == "," }.map(String.init)
    }

    static func audienceChoice(for audience: SlackAudience) -> SlackAudienceChoice {
        switch audience {
        case .members: .members
        case .membersAndGuests: .membersAndGuests
        case .selectedPeople: .selectedPeople
        }
    }

    func audience(for choice: SlackAudienceChoice) -> SlackAudience {
        switch choice {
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
