import Foundation

public struct GitHubAccount: Sendable {
    public let paths: DockPaths
    public let profileId: String
    private let settingsStore: SettingsStore
    private let credentials: GitHubCredentialStore

    public init(paths: DockPaths, profileId: String, locations: ProfileLocations = .init()) {
        self.paths = paths
        self.profileId = profileId
        self.settingsStore = SettingsStore(paths: paths, locations: locations)
        self.credentials = GitHubCredentialStore(paths: paths, profileId: profileId)
    }

    public func loadToken() throws -> String? {
        try credentials.load()
    }

    public func verify(token: String, expectedLogin: String, transport: (any GitHubTransport)? = nil) async throws -> String {
        let user = try await GitHubAPI(token: token, transport: transport).user()
        guard user.login.lowercased() == expectedLogin.lowercased() else {
            throw GitHubError.identityMismatch
        }
        return user.login
    }

    @discardableResult
    public func connect(
        token: String,
        expectedLogin: String,
        transport: (any GitHubTransport)? = nil
    ) async throws -> DoriProfile {
        let trimmedExpected = expectedLogin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedExpected.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil,
              !SlackContent.containsToken(trimmedExpected) else {
            throw SettingsValidationError.invalidGitHubLogin
        }
        try credentials.validate(token)
        let verifiedLogin = try await verify(token: token, expectedLogin: trimmedExpected, transport: transport)
        var savedProfile: DoriProfile?
        try credentials.replace(token) {
            savedProfile = try settingsStore.update(id: profileId) { current in
                var updated = current
                updated.github = GitHubSettings(login: verifiedLogin)
                return updated
            }
        }
        guard let savedProfile else {
            throw SettingsValidationError.unknownProfile(profileId)
        }
        return savedProfile
    }

    @discardableResult
    public func disconnect() throws -> DoriProfile {
        var savedProfile: DoriProfile?
        try credentials.replace(nil) {
            savedProfile = try settingsStore.update(id: profileId) { current in
                var updated = current
                updated.github = nil
                return updated
            }
        }
        guard let savedProfile else {
            throw SettingsValidationError.unknownProfile(profileId)
        }
        return savedProfile
    }
}
