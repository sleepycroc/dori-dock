import Foundation

/// Where the phone daemon keeps its private data: `_phone` inside the dori-dock root.
public struct PhonePaths: Sendable, Equatable {
    public let home: URL

    public init(paths: DockPaths) {
        home = paths.root.appendingPathComponent("_phone", isDirectory: true)
    }

    /// The daemon's local admin channel.
    public var socket: URL { home.appendingPathComponent("admin.sock") }
    public var logsDirectory: URL { home.appendingPathComponent("logs", isDirectory: true) }
    public var outputLog: URL { logsDirectory.appendingPathComponent("phone.out.log") }
    public var errorLog: URL { logsDirectory.appendingPathComponent("phone.err.log") }

    /// Present after an uninstall, so opening the app does not turn the daemon back on.
    public var disabled: URL { home.appendingPathComponent("disabled") }
}
