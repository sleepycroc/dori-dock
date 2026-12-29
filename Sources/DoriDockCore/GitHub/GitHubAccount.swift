import Foundation

public struct GitHubAccount: Sendable {
    /// Thrown when a connect attempt was retired before it reached the store; nothing was saved.
    public struct Superseded: Error, Equatable, Sendable {}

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

    /// Every editor and the CLI share one connect generation per profile. Connect records it at start and stores the
    /// token and login only if no Disconnect, Cancel or newer Connect bumped it meanwhile.
    @discardableResult
    public func connect(
        token: String,
        expectedLogin: String,
        transport: (any GitHubTransport)? = nil
    ) async throws -> DoriProfile {
        try credentials.validate(token)
        let attempt = try credentials.locked { try settingsStore.withExclusiveLock { try bumpGeneration() } }
        let verifiedLogin = try await verify(token: token, expectedLogin: expectedLogin, transport: transport)
        var savedProfile: DoriProfile?
        try credentials.replace(token, precondition: {
            try settingsStore.withExclusiveLock {
                guard try generation() == attempt else { throw Superseded() }
            }
        }) {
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

    /// Retires any connect attempt still waiting on GitHub without changing the stored account.
    public func cancelPendingConnect() throws {
        _ = try credentials.locked { try settingsStore.withExclusiveLock { try bumpGeneration() } }
    }

    @discardableResult
    public func disconnect() throws -> DoriProfile {
        var savedProfile: DoriProfile?
        try credentials.replace(nil) {
            savedProfile = try settingsStore.update(id: profileId) { current in
                _ = try bumpGeneration()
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

    private var generationFile: URL {
        paths.profileDirectory(profileId).appendingPathComponent("github-connect-generation")
    }

    /// Callers hold the data-root lock.
    private func generation() throws -> Int {
        guard let text = try? String(contentsOf: generationFile, encoding: .utf8) else { return 0 }
        return Int(text) ?? 0
    }

    private func bumpGeneration() throws -> Int {
        let next = try generation() + 1
        try FileManager.default.createDirectory(
            at: generationFile.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try String(next).write(to: generationFile, atomically: true, encoding: .utf8)
        return next
    }
}
