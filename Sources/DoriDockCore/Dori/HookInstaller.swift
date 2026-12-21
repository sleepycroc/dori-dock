import Foundation

public enum HookInstallError: Error {
    case invalidConfig
    case invalidHooks
}

public struct HookInstaller: Sendable {
    private let config: URL
    public let threadReply: [String]
    public let threadDone: [String]

    public init(profile: DoriProfile, cliPath: String, locations: ProfileLocations = .init()) {
        config = URL(fileURLWithPath: locations.configPath(for: profile)).resolvingSymlinksInPath()
        let arguments = ["--dori", profile.id, "--thread", "{thread}", "--text", "{text}", "--key", "{key}"]
        threadReply = [cliPath, "reply"] + arguments
        threadDone = [cliPath, "done"] + arguments
    }

    public func preview() throws -> Data {
        try merge().data
    }

    /// Returns the backup location, or nil when there was no prior config or no change.
    @discardableResult
    public func install() throws -> URL? {
        let change = try merge()
        guard change.changed else { return nil }
        let manager = FileManager.default
        var backup: URL?
        if change.existing {
            let stamp = Date().ISO8601Format().replacingOccurrences(of: ":", with: "-")
            let destination = config.appendingPathExtension("\(stamp).\(UUID().uuidString).bak")
            try manager.copyItem(at: config, to: destination)
            backup = destination
        } else {
            try manager.createDirectory(at: config.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try change.data.write(to: config, options: .atomic)
        return backup
    }

    private func merge() throws -> (data: Data, existing: Bool, changed: Bool) {
        let original: Data?
        do {
            original = try Data(contentsOf: config)
        } catch CocoaError.fileReadNoSuchFile {
            original = nil
        }
        var object: [String: Any] = [:]
        if let original {
            guard let parsed = try JSONSerialization.jsonObject(with: original) as? [String: Any] else {
                throw HookInstallError.invalidConfig
            }
            object = parsed
        }
        var hooks: [String: Any] = [:]
        if let value = object["hooks"] {
            guard let parsed = value as? [String: Any] else { throw HookInstallError.invalidHooks }
            hooks = parsed
        }
        if let original, hooks["threadReply"] as? [String] == threadReply, hooks["threadDone"] as? [String] == threadDone {
            return (original, true, false)
        }
        hooks["threadReply"] = threadReply
        hooks["threadDone"] = threadDone
        object["hooks"] = hooks
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return (data, original != nil, true)
    }
}
