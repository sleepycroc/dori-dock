import Darwin
import Foundation

public enum SettingsValidationError: LocalizedError, Equatable, CustomStringConvertible {
    case invalidId(String)
    case duplicateId(String)
    case unknownProfile(String)
    case emptyName(String)
    case relativePath(id: String, field: String)
    case sharedConfigPath(String)
    case sharedStateDirectory(String)
    case unreadableConfig(id: String, path: String, reason: String)
    case invalidOmoThread(String)
    case invalidOmoEnvironment(String)
    case invalidSpeechURL
    case emptySpeechModel
    case invalidSlackNames, invalidSlackMember, sharedSlackApp, invalidSlackMode, invalidSlackRequest
    case missingSlackOwner, invalidSlackChannel, invalidSlackGroup, slackRulesTooLong, slackTokenInRules
    case sharedGitHubLogin, invalidGitHubLogin

    public var errorDescription: String? { description }

    public var description: String {
        switch self {
        case .invalidSlackNames: "Enter both Slack app and owner names."
        case .invalidSlackRequest: "Use valid Slack requester IDs, conversation IDs and work types."
        case .invalidSlackMode: "Keep the built-in mode and use unique IDs, a name up to 100 characters and valid mode text."
        case .invalidSlackMember: "Enter Slack member IDs starting with U or W."
        case .missingSlackOwner: "Link your Slack account in Settings before enabling owner mentions."
        case .invalidSlackChannel: "Enter Slack channel IDs starting with C or G."
        case .invalidSlackGroup: "Enter Slack user group IDs starting with S."
        case .slackRulesTooLong: "Limit Slack owner rules to 2000 characters."
        case .slackTokenInRules: "Remove Slack tokens from owner rules before saving."
        case .sharedSlackApp: "Use a different Slack app for each profile."
        case .sharedGitHubLogin: "Use a different GitHub login for each profile."
        case .invalidGitHubLogin: "Expected a GitHub login."
        case .invalidSpeechURL:
            "Enter an HTTP or HTTPS speech server URL with a host and no credentials, query or fragment."
        case .emptySpeechModel: "Enter a model for the speech server."
        case .invalidId(let id):
            "Invalid profile ID '\(id)'. Use 1-40 lowercase letters, digits or hyphens, with no leading hyphen."
        case .duplicateId(let id): "Profile ID '\(id)' is already registered."
        case .unknownProfile(let id): "No profile is registered with ID '\(id)'."
        case .emptyName(let id): "Enter a name for profile '\(id)'."
        case .relativePath(let id, let field): "Use an absolute path for \(field) in profile '\(id)'."
        case .sharedConfigPath(let path): "Multiple profiles use the same config file: \(path)."
        case .sharedStateDirectory(let path): "Multiple profiles use the same state directory: \(path)."
        case .unreadableConfig(let id, let path, let reason):
            "Cannot read Dori config \(path) for profile '\(id)': \(reason)."
        case .invalidOmoThread(let id):
            "Enter the lead's omo thread for profile '\(id)': a value from omo thread list, without spaces."
        case .invalidOmoEnvironment(let id):
            "Enter the omo environment for profile '\(id)' as KEY=value pairs separated by spaces, "
                + "for example OMO_GPT_ACCOUNT=personal."
        }
    }
}

public struct SettingsStore: Sendable {
    private let paths: DockPaths
    private let locations: ProfileLocations

    public init(paths: DockPaths, locations: ProfileLocations) {
        self.paths = paths
        self.locations = locations
    }

    public func load() throws -> DockSettings {
        let data: Data
        do {
            data = try Data(contentsOf: paths.settingsFile)
        } catch CocoaError.fileReadNoSuchFile {
            return DockSettings()
        }
        return try JSONDecoder().decode(DockSettings.self, from: data)
    }

    public func save(_ settings: DockSettings) throws {
        try persist(settings, checkStateDirectories: false)
    }

    private func persist(_ input: DockSettings, checkStateDirectories: Bool) throws {
        var settings = input
        for index in settings.profiles.indices {
            if settings.profiles[index].configPath.isEmpty {
                settings.profiles[index].configPath = DoriProfile.defaultConfigPath
            }
            if settings.profiles[index].stateDirOverride == "" {
                settings.profiles[index].stateDirOverride = nil
            }
        }
        try validate(settings)
        if checkStateDirectories { try validateStateDirectories(settings.profiles) }
        let data = try JSONEncoder().encode(settings)
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        try data.write(to: paths.settingsFile, options: .atomic)
    }

    public func add(_ profile: DoriProfile) throws {
        try withExclusiveLock {
            var settings = try load()
            settings.profiles.append(profile)
            try persist(settings, checkStateDirectories: true)
        }
    }

    public func update(_ profile: DoriProfile) throws {
        try update(id: profile.id) { _ in profile }
    }

    /// Loads, transforms, validates and persists a single profile atomically under the data-root exclusive lock,
    /// and returns the saved profile.
    @discardableResult
    public func update(id: String, transform: (DoriProfile) throws -> DoriProfile) throws -> DoriProfile {
        try withExclusiveLock {
            var settings = try load()
            guard let index = settings.profiles.firstIndex(where: { $0.id == id }) else {
                throw SettingsValidationError.unknownProfile(id)
            }
            let updated = try transform(settings.profiles[index])
            guard updated.id == id else {
                throw SettingsValidationError.invalidId(updated.id)
            }
            settings.profiles[index] = updated
            try persist(settings, checkStateDirectories: true)
            return updated
        }
    }

    /// Runs `body` with the latest saved profile while holding the data-root exclusive lock, so a check against
    /// saved settings and the write that depends on it cannot interleave with a settings update.
    public func withLatest<T>(id: String, _ body: (DoriProfile) throws -> T) throws -> T {
        try withExclusiveLock {
            guard let profile = try load().profiles.first(where: { $0.id == id }) else {
                throw SettingsValidationError.unknownProfile(id)
            }
            return try body(profile)
        }
    }

    func withExclusiveLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        let fd = open(paths.root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        return try body()
    }

    public func remove(_ id: String) throws {
        var settings = try load()
        guard let index = settings.profiles.firstIndex(where: { $0.id == id }) else {
            throw SettingsValidationError.unknownProfile(id)
        }
        settings.profiles.remove(at: index)
        if settings.selectedProfileId == id { settings.selectedProfileId = nil }
        try save(settings)
    }

    public func select(_ id: String?) throws {
        var settings = try load()
        settings.selectedProfileId = id
        try save(settings)
    }

    /// Checks settings without parsing external Dori configs.
    public func validate(_ settings: DockSettings) throws {
        for case .server(let server) in [settings.voice.recognition, settings.voice.speech] {
            _ = try server.validatedURL()
        }
        var ids = Set<String>()
        var configs = Set<String>()
        var apps = Set<String>()
        var bots = Set<String>()
        var githubLogins = Set<String>()
        for profile in settings.profiles {
            if let login = profile.github?.login {
                guard login.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil, !SlackContent.containsToken(login) else {
                    throw SettingsValidationError.invalidGitHubLogin
                }
                guard githubLogins.insert(login.lowercased()).inserted else {
                    throw SettingsValidationError.sharedGitHubLogin
                }
            }
            if let slack = profile.slack {
                try slack.ownerMention.validate()
                try slack.validateModes()
                try slack.capabilities.requests.validate()
                guard [slack.appName, slack.ownerName].allSatisfy({
                    !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }) else { throw SettingsValidationError.invalidSlackNames }
                if case .selectedPeople(let people) = slack.whoCanAsk,
                   people.contains(where: { !SlackSettings.isMemberID($0) }) {
                    throw SettingsValidationError.invalidSlackMember
                }
                if let app = slack.appId, !apps.insert(app).inserted { throw SettingsValidationError.sharedSlackApp }
                if let bot = slack.botUserId, !bots.insert(bot).inserted { throw SettingsValidationError.sharedSlackApp }
            }
            let id = profile.id
            guard id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil else {
                throw SettingsValidationError.invalidId(id)
            }
            guard ids.insert(id).inserted else { throw SettingsValidationError.duplicateId(id) }
            guard !profile.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SettingsValidationError.emptyName(id)
            }
            guard locations.expand(profile.workingDirectory).hasPrefix("/") else {
                throw SettingsValidationError.relativePath(id: id, field: "working directory")
            }
            let config = locations.configPath(for: profile)
            guard config.hasPrefix("/") else {
                throw SettingsValidationError.relativePath(id: id, field: "config file")
            }
            guard configs.insert(URL(fileURLWithPath: config).resolvingSymlinksInPath().path).inserted else {
                throw SettingsValidationError.sharedConfigPath(config)
            }
            if let path = profile.stateDirOverride, !path.isEmpty, !locations.expand(path).hasPrefix("/") {
                throw SettingsValidationError.relativePath(id: id, field: "state directory override")
            }
            switch profile.delivery {
            case .inboundFile:
                break
            case .omoThread(let thread, let environment):
                // A leading hyphen would reach omo as an option instead of the target.
                guard !thread.isEmpty, !thread.hasPrefix("-"), !thread.contains(where: \.isWhitespace) else {
                    throw SettingsValidationError.invalidOmoThread(id)
                }
                for (key, value) in environment {
                    guard key.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil, !value.isEmpty,
                          !value.contains(where: \.isNewline) else {
                        throw SettingsValidationError.invalidOmoEnvironment(id)
                    }
                }
            }
        }
        if let selected = settings.selectedProfileId, !ids.contains(selected) {
            throw SettingsValidationError.unknownProfile(selected)
        }
    }

    private func validateStateDirectories(_ profiles: [DoriProfile]) throws {
        var states = Set<String>()
        for profile in profiles {
            let state = try stateDirectory(for: profile, config: locations.configPath(for: profile))
            guard state.hasPrefix("/") else {
                throw SettingsValidationError.relativePath(id: profile.id, field: "state directory")
            }
            guard states.insert(URL(fileURLWithPath: state).resolvingSymlinksInPath().path).inserted else {
                throw SettingsValidationError.sharedStateDirectory(state)
            }
        }
    }

    private func stateDirectory(for profile: DoriProfile, config: String) throws -> String {
        let files = FileManager.default
        var directory: ObjCBool = false
        if files.fileExists(atPath: config, isDirectory: &directory),
           directory.boolValue || !files.isReadableFile(atPath: config) {
            throw SettingsValidationError.unreadableConfig(id: profile.id, path: config, reason: "expected a readable file")
        }
        do {
            // An override bypasses config parsing in ProfileLocations, but hooks still need a valid config.
            if profile.stateDirOverride != nil {
                var base = profile
                base.stateDirOverride = nil
                _ = try locations.effectiveStateDirectory(for: base)
            }
            return try locations.effectiveStateDirectory(for: profile)
        } catch ProfileLocationError.unreadableConfig(let path, let reason) {
            throw SettingsValidationError.unreadableConfig(id: profile.id, path: path, reason: reason)
        }
    }
}
