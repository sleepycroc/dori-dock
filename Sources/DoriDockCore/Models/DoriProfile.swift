/// The terminal runtime a Dori runs its sessions on.
public enum SessionRuntime: String, Codable, Sendable, CaseIterable {
    case herdr
    case hc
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

    public static let defaultConfigPath = "~/.dori/config.json"

    public init(
        id: String,
        name: String,
        workingDirectory: String,
        configPath: String = DoriProfile.defaultConfigPath,
        stateDirOverride: String? = nil,
        runtime: SessionRuntime = .hc,
        leadSession: String? = nil
    ) {
        self.id = id
        self.name = name
        self.workingDirectory = workingDirectory
        self.configPath = configPath
        self.stateDirOverride = stateDirOverride
        self.runtime = runtime
        self.leadSession = leadSession
    }
}
