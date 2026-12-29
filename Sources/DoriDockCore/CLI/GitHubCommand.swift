import Foundation

struct GitHubCommand {
    private enum Action {
        case connect(String), disconnect, status, poll, listen
    }

    private let id: String
    private let action: Action

    init(_ arguments: ArraySlice<String>) throws {
        let usage = UsageError(message: "Invalid GitHub arguments. See dori-dock --help.")
        var iterator = arguments.makeIterator()
        guard let name = iterator.next() else { throw usage }
        var options: [String: String] = [:]
        var once = false
        while let key = iterator.next() {
            if key == "--once", name == "poll", !once { once = true; continue }
            guard ["--dori", "--login"].contains(key), options[key] == nil,
                  let value = iterator.next(), !value.hasPrefix("--"),
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw usage }
            options[key] = value
        }
        guard let id = options["--dori"] else { throw usage }
        self.id = id
        switch (name, options["--login"]) {
        case ("connect", let login?): action = .connect(login)
        case ("disconnect", nil): action = .disconnect
        case ("status", nil): action = .status
        case ("poll", nil) where once: action = .poll
        case ("listen", nil): action = .listen
        default: throw usage
        }
    }

    func run(paths: DockPaths, transport: (any GitHubTransport)?, omo: OmoClient,
             stdin: @Sendable () -> String?) async throws -> CLIResult {
        let settings = SettingsStore(paths: paths, locations: .init())
        let config = try settings.load()
        try settings.validate(config)
        guard let profile = config.profiles.first(where: { $0.id == id }) else {
            throw UsageError(message: "Expected a registered profile.")
        }
        let credentials = GitHubCredentialStore(paths: paths, profileId: id)

        func save(_ token: String?, account: GitHubSettings?) throws {
            // Keep the credential lock through validation and restore the old token if persistence fails.
            try credentials.replace(token) {
                try settings.update(id: id) { current in
                    var updated = current
                    updated.github = account
                    return updated
                }
            }
        }

        func verify(_ token: String, expected: String) async throws -> String {
            let user = try await GitHubAPI(token: token, transport: transport).user()
            guard user.login.lowercased() == expected.lowercased() else { throw GitHubError.identityMismatch }
            return user.login
        }

        switch action {
        case .poll, .listen:
            guard profile.github != nil, try credentials.load() != nil else {
                throw UsageError(message: "Connect GitHub for this profile first.")
            }
            let source = GitHubSource(profileId: id, paths: paths, transport: transport, omo: omo)
            if case .poll = action { try await source.pollOnce() }
            else { await source.listen() }
            return .success()
        case .connect(let expected):
            guard let token = stdin() else { throw UsageError(message: "Expected a token on stdin.") }
            try credentials.validate(token)
            let login = try await verify(token, expected: expected)
            try save(token, account: GitHubSettings(login: login))
            return .success("connected as \(login)")
        case .disconnect:
            try save(nil, account: nil)
            return .success("not connected")
        case .status:
            guard let login = profile.github?.login, let token = try credentials.load() else {
                return .success("not connected")
            }
            let summary = "connected as \(login)"
            do {
                _ = try await verify(token, expected: login)
                return .success("\(summary)\nGET /user: OK")
            } catch let error as GitHubError {
                return .failure("\(summary); GET /user: \(error.localizedDescription)")
            }
        }
    }
}
