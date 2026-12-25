import Foundation

public enum ProfileLocationError: Error, Equatable, CustomStringConvertible {
    /// The config file exists but is not a JSON object, or its `stateDir` is not a string.
    case unreadableConfig(path: String, reason: String)

    public var description: String {
        switch self {
        case let .unreadableConfig(path, reason): "cannot read Dori config \(path): \(reason)"
        }
    }
}

/// Resolves where a profile's Dori keeps its config and its state, the way Dori mode resolves them:
/// the config file is `configPath` (`DORI_CONFIG`), and the state dir is the override (`DORI_STATE_DIR`),
/// else the config's `stateDir`, else `~/.dori/state`; `~` is expanded.
public struct ProfileLocations: Sendable {
    public let homeDirectory: String

    public init(homeDirectory: String = NSHomeDirectory()) {
        self.homeDirectory = homeDirectory
    }

    public var defaultStateDirectory: String {
        (homeDirectory as NSString).appendingPathComponent(".dori/state")
    }

    public func expand(_ path: String) -> String {
        (PathExpansion.expand(path, home: homeDirectory) as NSString).standardizingPath
    }

    /// The folder that a profile's relative evidence is relative to.
    func workingDirectory(for profile: DoriProfile) -> URL {
        URL(fileURLWithPath: expand(profile.workingDirectory), isDirectory: true)
    }

    /// The file that evidence names with a file URL, a full path or a path relative to the profile's working folder.
    public func evidenceFile(_ evidence: String, for profile: DoriProfile) -> URL {
        if let url = URL(string: evidence), url.isFileURL { return url }
        return URL(fileURLWithPath: expand(evidence), relativeTo: workingDirectory(for: profile))
    }

    public func configPath(for profile: DoriProfile) -> String {
        let raw = profile.configPath.isEmpty ? DoriProfile.defaultConfigPath : profile.configPath
        return expand(raw)
    }

    public func effectiveStateDirectory(for profile: DoriProfile) throws -> String {
        if let override = profile.stateDirOverride, !override.isEmpty {
            return expand(override)
        }
        let path = configPath(for: profile)
        guard let data = FileManager.default.contents(atPath: path) else {
            return defaultStateDirectory
        }
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ProfileLocationError.unreadableConfig(path: path, reason: "not valid JSON")
        }
        guard let config = object as? [String: Any] else {
            throw ProfileLocationError.unreadableConfig(path: path, reason: "not a JSON object")
        }
        switch config["stateDir"] {
        case nil, is NSNull:
            return defaultStateDirectory
        case let stateDir as String where !stateDir.isEmpty:
            return expand(stateDir)
        default:
            throw ProfileLocationError.unreadableConfig(path: path, reason: "stateDir is not a non-empty string")
        }
    }
}
