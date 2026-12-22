/// The terminal runtime a Dori runs its sessions on.
public enum SessionRuntime: String, Codable, Sendable, CaseIterable {
    case herdr
    case hc
}

/// How an owner message reaches a lead that is in the middle of a turn.
public enum LeadSendMode: String, Codable, Sendable, CaseIterable {
    /// Reaches the lead now: inside its running turn, or as a new turn when it is idle.
    case steer
    /// Waits behind the running turn and starts once that turn ends.
    case followUp = "follow-up"

    public var other: LeadSendMode {
        switch self {
        case .steer: .followUp
        case .followUp: .steer
        }
    }
}

/// How dori-dock hands owner messages to the lead.
public enum LeadDelivery: Codable, Hashable, Sendable {
    /// Appends `INBOUND` lines to the profile's inbound file, which the lead watches with `dori-dock inbound`.
    /// Works with any agent harness that can monitor a command.
    case inboundFile
    /// Delivers each `INBOUND` line into the lead's omo session with `omo thread send`.
    /// `environment` is added to the omo command's environment, for a lead that runs under another
    /// omo account than the one dori-dock's environment selects.
    case omoThread(thread: String, mode: LeadSendMode, environment: [String: String] = [:])

    private enum CodingKeys: CodingKey { case type, thread, mode, environment }
    private enum Kind: String, Codable { case inboundFile, omoThread }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switch try values.decode(Kind.self, forKey: .type) {
        case .inboundFile:
            self = .inboundFile
        case .omoThread:
            self = .omoThread(
                thread: try values.decode(String.self, forKey: .thread),
                mode: try values.decodeIfPresent(LeadSendMode.self, forKey: .mode) ?? .steer,
                environment: try values.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .inboundFile:
            try values.encode(Kind.inboundFile, forKey: .type)
        case .omoThread(let thread, let mode, let environment):
            try values.encode(Kind.omoThread, forKey: .type)
            try values.encode(thread, forKey: .thread)
            try values.encode(mode, forKey: .mode)
            if !environment.isEmpty { try values.encode(environment, forKey: .environment) }
        }
    }

    /// The mode for one message: the owner's choice for it, else the profile's mode, flipped by the
    /// alternate send shortcut. The inbound file has no modes.
    public func sendMode(choice: LeadSendMode?, alternate: Bool) -> LeadSendMode? {
        switch self {
        case .inboundFile:
            nil
        case .omoThread(_, let mode, _):
            alternate ? (choice ?? mode).other : choice ?? mode
        }
    }

    public func with(mode: LeadSendMode) -> LeadDelivery {
        switch self {
        case .inboundFile: .inboundFile
        case .omoThread(let thread, _, let environment): .omoThread(thread: thread, mode: mode, environment: environment)
        }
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

    public static let defaultConfigPath = "~/.dori/config.json"

    public init(
        id: String,
        name: String,
        workingDirectory: String,
        configPath: String = DoriProfile.defaultConfigPath,
        stateDirOverride: String? = nil,
        runtime: SessionRuntime = .hc,
        leadSession: String? = nil,
        delivery: LeadDelivery = .inboundFile
    ) {
        self.id = id
        self.name = name
        self.workingDirectory = workingDirectory
        self.configPath = configPath
        self.stateDirOverride = stateDirOverride
        self.runtime = runtime
        self.leadSession = leadSession
        self.delivery = delivery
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
    }
}
