import Foundation

/// Where dori-dock keeps its own data: `~/.dori-dock`, or `DORI_DOCK_HOME` when set.
public struct DockPaths: Sendable, Equatable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// Resolves the data root from the environment and the home directory.
    public init(environment: [String: String] = ProcessInfo.processInfo.environment, homeDirectory: String = NSHomeDirectory()) {
        if let custom = environment["DORI_DOCK_HOME"], !custom.isEmpty {
            root = URL(fileURLWithPath: PathExpansion.expand(custom, home: homeDirectory), isDirectory: true)
        } else {
            root = URL(fileURLWithPath: homeDirectory, isDirectory: true).appendingPathComponent(".dori-dock", isDirectory: true)
        }
    }

    public var settingsFile: URL { root.appendingPathComponent("settings.json") }

    public func profileDirectory(_ profileId: String) -> URL {
        root.appendingPathComponent(profileId, isDirectory: true)
    }

    public func storeFile(_ profileId: String) -> URL {
        profileDirectory(profileId).appendingPathComponent("store.sqlite")
    }

    public func attachmentsDirectory(_ profileId: String) -> URL {
        profileDirectory(profileId).appendingPathComponent("attachments", isDirectory: true)
    }

    /// The file the Dori lead watches with `dori-dock inbound` for `INBOUND` lines.
    public func inboundFile(_ profileId: String) -> URL {
        profileDirectory(profileId).appendingPathComponent("inbound.log")
    }

    public func inboundOffsetFile(_ profileId: String) -> URL {
        profileDirectory(profileId).appendingPathComponent("inbound.offset")
    }
}

/// `~` expansion the way Dori mode does it: a leading `~` or `~/` means the home directory.
public enum PathExpansion {
    public static func expand(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(path.dropFirst(2))) }
        return path
    }
}
