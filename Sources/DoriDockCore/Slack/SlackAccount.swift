import Darwin
import Foundation

/// A single snapshot prevents a token replacement from switching workspaces mid-request.
public struct SlackAccount: Sendable, Equatable {
    let profile: DoriProfile
    let paths: DockPaths
    let settings: SlackSettings
    private let tokens: [String: String]

    public init(profile: DoriProfile, paths: DockPaths = DockPaths()) throws {
        guard let slack = profile.slack else { throw UsageError(message: "Attach Slack to this profile first.") }
        self.profile = profile
        self.paths = paths
        settings = slack
        tokens = try SlackCredentialStore(paths: paths, profileId: profile.id).snapshot()
    }

    public var canListen: Bool { settings.enabled && tokens["bot"] != nil && tokens["app"] != nil }

    func token(_ kind: SlackCredentialStore.Kind) throws -> String {
        guard let token = tokens[kind.rawValue] else {
            throw UsageError(message: "A Slack \(kind.rawValue) token is required.")
        }
        return token
    }

    struct Identity: Sendable {
        let team, bot: String
        let verified: SlackSettings
        let botName: String
        var botId: String?
    }

    func identity(api: SlackAPI) async throws -> Identity {
        let bot = try token(.bot)
        let auth = try await api.authTest(bot)
        guard let team = auth.teamId, !team.isEmpty, let user = auth.userId, !user.isEmpty,
              settings.teamId == nil || settings.teamId == team,
              settings.botUserId == nil || settings.botUserId == user else { throw SlackError.identityMismatch }
        var app = try auth.applicationID()
        if app == nil { app = try await api.user(user, token: bot).profile?.apiAppId }
        guard settings.appId == nil || settings.appId == app,
              ![team, user, app].compactMap({ $0 }).contains(where: SlackContent.containsToken) else {
            throw SlackError.identityMismatch
        }
        var verified = settings
        verified.teamId = team
        verified.teamName = (auth.team ?? settings.teamName).map(SlackContent.redacted)
        verified.appId = app
        verified.botUserId = user
        return Identity(team: team, bot: user, verified: verified, botName: SlackContent.redacted(auth.user ?? user),
                        botId: auth.botId)
    }

    func checkUser(_ identity: Identity, api: SlackAPI) async throws -> String {
        let user = try token(.user)
        let auth = try await api.authTest(user)
        guard auth.teamId == identity.team, let expected = identity.verified.appId, !expected.isEmpty,
              try auth.applicationID() == expected else { throw SlackError.identityMismatch }
        return user
    }

    func checkApp(_ identity: Identity, api: SlackAPI,
                  listen: (@Sendable (URLSessionWebSocketTask) async throws -> Void)? = nil) async throws {
        let app = try token(.app)
        guard let expected = identity.verified.appId, !expected.isEmpty else { throw SlackError.identityMismatch }
        do {
            let auth = try await api.authTest(app)
            if let team = auth.teamId, team != identity.team { throw SlackError.identityMismatch }
            if let id = try auth.applicationID() {
                guard id == expected else { throw SlackError.identityMismatch }
                if listen == nil { return }
            }
        } catch SlackError.api("not_allowed_token_type"), SlackError.api("invalid_auth") {
            // Some app-level tokens can only prove their identity in a Socket Mode hello.
        }
        let url = try await api.open(app)
        // The URL's app_id is an opaque hash; the hello message carries the real app ID.
        try await SocketModeClient.connect(url: url, appId: expected, listen: listen)
    }

    public func status(api: SlackAPI = SlackAPI()) async throws -> String {
        let identity = try await identity(api: api)
        if tokens["app"] != nil { try await checkApp(identity, api: api) }
        if tokens["user"] != nil { _ = try await checkUser(identity, api: api) }
        try bind(identity)
        return """
        Team: \(identity.verified.teamName ?? "unknown") (\(identity.team))
        App: \(SlackContent.redacted(settings.appName)) (\(identity.verified.appId ?? "unknown"))
        Bot: \(identity.botName) (\(identity.bot))
        Stored tokens: \(tokens.keys.sorted().joined(separator: ", "))
        """
    }

    // A running listener must see edits made by a separate CLI process.
    func currentSettings(_ identity: Identity) throws -> SlackSettings {
        try currentPolicy(identity).settings
    }

    func currentPolicy(_ identity: Identity) throws -> (settings: SlackSettings, blocks: DockBlocks) {
        let config = try SettingsStore(paths: paths, locations: .init()).load()
        guard let current = config.profiles.first(where: { $0.id == profile.id }), let saved = current.slack,
              matches(saved, identity) else { throw SlackError.identityMismatch }
        return (saved, current.blocks ?? .init())
    }

    private func matches(_ saved: SlackSettings, _ identity: Identity) -> Bool {
        [settings, identity.verified].contains {
            saved.enabled == $0.enabled && saved.appName == $0.appName && saved.teamId == $0.teamId
                && saved.teamName == $0.teamName && saved.botUserId == $0.botUserId && saved.appId == $0.appId
        }
    }

    func bind(_ identity: Identity) throws {
        try updateSettings { saved in
            guard matches(saved, identity) else { throw SlackError.identityMismatch }
            var bound = saved
            bound.teamId = identity.team
            bound.teamName = identity.verified.teamName
            bound.botUserId = identity.bot
            bound.appId = identity.verified.appId
            return bound
        }
    }

    func saveBehavior(_ value: SlackSettings) throws {
        try updateSettings { saved in
            guard saved == settings else {
                throw UsageError(message: "Slack settings changed. Read the current settings and retry.")
            }
            return value
        }
    }

    /// Serialize binding and mention edits. Re-read after network I/O.
    private func updateSettings(_ change: (SlackSettings) throws -> SlackSettings) throws {
        try Task.checkCancellation()
        let fd = open(paths.root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw SlackCredentialStore.Failure.unavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw SlackCredentialStore.Failure.unavailable }
        let store = SettingsStore(paths: paths, locations: .init())
        var current = try store.load()
        guard let index = current.profiles.firstIndex(where: { $0.id == profile.id }),
              let saved = current.profiles[index].slack,
              try SlackCredentialStore(paths: paths, profileId: profile.id).snapshot() == tokens else {
            throw SlackError.identityMismatch
        }
        let updated = try change(saved)
        current.profiles[index].slack = updated
        if saved != updated { try store.save(current) }
        else { try store.validate(current) }
    }
}

private extension SlackIdentity {
    func applicationID() throws -> String? {
        if let apiAppId, let appId, apiAppId != appId { throw SlackError.identityMismatch }
        return apiAppId ?? appId
    }
}
