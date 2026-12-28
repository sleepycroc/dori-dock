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
    }

    func identity(api: SlackAPI) async throws -> Identity {
        let bot = try token(.bot)
        let auth = try await api.authTest(bot)
        guard let team = auth.teamId, !team.isEmpty, let user = auth.userId, !user.isEmpty,
              settings.teamId == nil || settings.teamId == team,
              settings.botUserId == nil || settings.botUserId == user else { throw SlackError.identityMismatch }
        var app = try auth.applicationID()
        if app == nil { app = try await api.user(user, token: bot).profile?.apiAppId }
        guard settings.appId == nil || settings.appId == app else { throw SlackError.identityMismatch }
        var verified = settings
        verified.teamId = team
        verified.teamName = auth.team ?? settings.teamName
        verified.appId = app
        verified.botUserId = user
        return Identity(team: team, bot: user, verified: verified, botName: auth.user ?? user)
    }

    func checkUser(_ identity: Identity, api: SlackAPI) async throws -> String {
        let user = try token(.user)
        let auth = try await api.authTest(user)
        guard auth.teamId == identity.team, let expected = identity.verified.appId, !expected.isEmpty,
              try auth.applicationID() == expected else { throw SlackError.identityMismatch }
        return user
    }

    public func status(api: SlackAPI = SlackAPI()) async throws -> String {
        let identity = try await identity(api: api)
        if let app = tokens["app"] {
            do {
                let auth = try await api.authTest(app)
                if let team = auth.teamId, team != identity.team { throw SlackError.identityMismatch }
                if let id = auth.apiAppId ?? auth.appId, id != identity.verified.appId {
                    throw SlackError.identityMismatch
                }
            } catch SlackError.api("not_allowed_token_type"), SlackError.api("invalid_auth") {
                // App-level tokens may only authorize Socket Mode, not workspace methods.
                let url = try await api.open(app)
                let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                    .first { $0.name == "app_id" }?.value
                if let id, id != identity.verified.appId { throw SlackError.identityMismatch }
            }
        }
        if tokens["user"] != nil { _ = try await checkUser(identity, api: api) }
        try bind(identity)
        var report = """
        Team: \(identity.verified.teamName ?? "unknown") (\(identity.team))
        App: \(settings.appName) (\(identity.verified.appId ?? "unknown"))
        Bot: \(identity.botName) (\(identity.bot))
        Stored tokens: \(tokens.keys.sorted().joined(separator: ", "))
        """
        for secret in tokens.values { report = report.replacingOccurrences(of: secret, with: "[redacted]") }
        return report
    }

    /// Serialize first binding across simultaneous profile connections. Re-read after network I/O.
    func bind(_ identity: Identity) throws {
        try Task.checkCancellation()
        let fd = open(paths.root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw SlackCredentialStore.Failure.unavailable }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw SlackCredentialStore.Failure.unavailable }
        let store = SettingsStore(paths: paths, locations: .init())
        var current = try store.load()
        guard let index = current.profiles.firstIndex(where: { $0.id == profile.id }),
              let saved = current.profiles[index].slack, saved == settings || saved == identity.verified,
              try SlackCredentialStore(paths: paths, profileId: profile.id).snapshot() == tokens else {
            throw SlackError.identityMismatch
        }
        current.profiles[index].slack = identity.verified
        if saved != identity.verified { try store.save(current) }
        else { try store.validate(current) }
    }
}

private extension SlackIdentity {
    func applicationID() throws -> String? {
        if let apiAppId, let appId, apiAppId != appId { throw SlackError.identityMismatch }
        return apiAppId ?? appId
    }
}
