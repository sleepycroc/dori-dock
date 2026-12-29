/// The terminal runtime a Dori runs its sessions on.
public enum SessionRuntime: String, Codable, Sendable, CaseIterable {
    case herdr
    case hc
}

/// How dori-dock hands owner messages to the lead.
public enum LeadDelivery: Codable, Hashable, Sendable {
    /// Appends `INBOUND` lines to the profile's inbound file, which the lead watches with `dori-dock inbound`.
    /// Works with any agent harness that can monitor a command.
    case inboundFile
    /// Delivers each `INBOUND` line into the lead's omo session with `omo thread send`.
    /// `environment` is added to the omo command's environment, for a lead that runs under another
    /// omo account than the one dori-dock's environment selects.
    case omoThread(thread: String, environment: [String: String] = [:])

    private enum CodingKeys: CodingKey { case type, thread, environment }
    private enum Kind: String, Codable { case inboundFile, omoThread }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(Kind.self, forKey: .type) {
        case .inboundFile:
            self = .inboundFile
        case .omoThread:
            self = .omoThread(
                thread: try values.decode(String.self, forKey: .thread),
                environment: try values.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .inboundFile:
            try values.encode(Kind.inboundFile, forKey: .type)
        case .omoThread(let thread, let environment):
            try values.encode(Kind.omoThread, forKey: .type)
            try values.encode(thread, forKey: .thread)
            if !environment.isEmpty { try values.encode(environment, forKey: .environment) }
        }
    }
}

public struct GitHubSettings: Codable, Hashable, Sendable {
    public let login: String

    public init(login: String) {
        self.login = login
    }
}

/// One registered Dori. Every path comes from the user's settings; nothing is tied to this machine.
public struct DoriProfile: Codable, Hashable, Sendable, Identifiable {
    /// Lowercase slug, unique across profiles. Used in hook routing (`--dori <id>`) and data folder names.
    public var id: String
    public var name: String
    /// The folder this Dori works in.
    public var workingDirectory: String
    /// The Dori-mode config file (`DORI_CONFIG`). Defaults to `~/.dori/config.json`.
    public var configPath: String
    /// Overrides the config's `stateDir` (what `DORI_STATE_DIR` would set for that Dori).
    public var stateDirOverride: String?
    public var runtime: SessionRuntime
    /// The lead's herdr pane or hc terminal id. Informational; used in the lead instructions.
    public var leadSession: String?
    public var delivery: LeadDelivery
    public var slack: SlackSettings?
    public var github: GitHubSettings?
    public var blocks: DockBlocks?

    public static let defaultConfigPath = "~/.dori/config.json"

    public init(
        id: String,
        name: String,
        workingDirectory: String,
        configPath: String = DoriProfile.defaultConfigPath,
        stateDirOverride: String? = nil,
        runtime: SessionRuntime = .hc,
        leadSession: String? = nil,
        delivery: LeadDelivery = .inboundFile,
        slack: SlackSettings? = nil,
        github: GitHubSettings? = nil,
        blocks: DockBlocks? = nil
    ) {
        self.id = id
        self.name = name
        self.workingDirectory = workingDirectory
        self.configPath = configPath
        self.stateDirOverride = stateDirOverride
        self.runtime = runtime
        self.leadSession = leadSession
        self.delivery = delivery
        self.slack = slack
        self.github = github
        self.blocks = blocks
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        workingDirectory = try values.decode(String.self, forKey: .workingDirectory)
        configPath = try values.decode(String.self, forKey: .configPath)
        stateDirOverride = try values.decodeIfPresent(String.self, forKey: .stateDirOverride)
        runtime = try values.decode(SessionRuntime.self, forKey: .runtime)
        leadSession = try values.decodeIfPresent(String.self, forKey: .leadSession)
        // Profiles saved before delivery was configurable keep using the inbound file.
        delivery = try values.decodeIfPresent(LeadDelivery.self, forKey: .delivery) ?? .inboundFile
        slack = try values.decodeIfPresent(SlackSettings.self, forKey: .slack)
        github = try values.decodeIfPresent(GitHubSettings.self, forKey: .github)
        blocks = try values.decodeIfPresent(DockBlocks.self, forKey: .blocks)
    }
}
