import AppKit
import DoriDockCore
import Foundation

enum SlackAudienceChoice: String, CaseIterable, Sendable {
    case members
    case membersAndGuests
    case selectedPeople
}

struct SlackTokenDraft: Equatable {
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

    mutating func refresh(profileId: String, paths: DockPaths) {
        guard SlackProfileEditorState.isValidProfileId(profileId) else {
            stored = false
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

    mutating func save(profileId: String, paths: DockPaths) -> Bool {
        guard SlackProfileEditorState.isValidProfileId(profileId) else {
            message = "Enter a valid Profile ID before saving tokens."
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

    mutating func remove(profileId: String, paths: DockPaths) -> Bool {
        guard SlackProfileEditorState.isValidProfileId(profileId) else {
            input = ""
            stored = false
            message = ""
            isError = false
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

    init(slack: SlackSettings?) {
        if case .selectedPeople(let ids) = slack?.whoCanAsk {
            selectedMemberIDsText = ids.joined(separator: ", ")
        }
    }

    static func isValidProfileId(_ id: String) -> Bool {
        id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil
    }

    static func parseMemberIDs(_ text: String) -> [String] {
        text.split { $0.isWhitespace || $0 == "," }
            .map(String.init)
            .filter { !$0.isEmpty }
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

    mutating func refreshTokens(profileId: String, paths: DockPaths) {
        botToken.refresh(profileId: profileId, paths: paths)
        appToken.refresh(profileId: profileId, paths: paths)
        userToken.refresh(profileId: profileId, paths: paths)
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
        result: Result<(summary: String, reloaded: DoriProfile?), Error>,
        form: inout ProfileForm
    ) -> Bool {
        guard generation == checkGeneration else { return false }
        checkingConnection = false
        switch result {
        case .success(let value):
            if let reloaded = value.reloaded {
                syncIdentity(from: reloaded, into: &form)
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

    static func performConnectionCheck(
        draftProfile: DoriProfile,
        originalProfile: DoriProfile?,
        store: SettingsStore,
        paths: DockPaths = DockPaths(),
        api: SlackAPI = SlackAPI()
    ) async throws -> (summary: String, reloaded: DoriProfile?) {
        let editing = originalProfile != nil
        var addedTemporaryProfile = false
        var updatedOriginal = false
        func restoreIfNeeded(verifiedSlack: SlackSettings? = nil) {
            if addedTemporaryProfile {
                try? store.remove(draftProfile.id)
            } else if updatedOriginal, var restored = originalProfile {
                if let verifiedSlack, var originalSlack = restored.slack {
                    originalSlack.teamId = verifiedSlack.teamId
                    originalSlack.teamName = verifiedSlack.teamName
                    originalSlack.appId = verifiedSlack.appId
                    originalSlack.botUserId = verifiedSlack.botUserId
                    restored.slack = originalSlack
                }
                try? store.update(restored)
            }
        }

        let credentials = SlackCredentialStore(paths: paths, profileId: draftProfile.id)
        guard try credentials.hasToken(kind: .bot) else {
            throw MissingBotTokenError()
        }
        if editing {
            try store.update(draftProfile)
            updatedOriginal = true
        } else {
            try store.add(draftProfile)
            addedTemporaryProfile = true
        }

        do {
            let account = try SlackAccount(profile: draftProfile, paths: paths)
            let summary = try await account.status(api: api)
            try Task.checkCancellation()
            let reloaded = try store.load().profiles.first(where: { $0.id == draftProfile.id })
            restoreIfNeeded(verifiedSlack: reloaded?.slack)
            return (summary, reloaded)
        } catch {
            restoreIfNeeded()
            throw error
        }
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
