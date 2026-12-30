import Darwin
import Foundation

public enum PhoneAgentError: Error, Equatable, CustomStringConvertible {
    case scratchRoot(String)
    case daemonMissing(String)
    case launchctl(command: String, status: Int32, output: String)

    public var description: String {
        switch self {
        case .scratchRoot(let path):
            "Phone install and uninstall require the default dock root. Unset DORI_DOCK_HOME (current root: \(path))."
        case .daemonMissing(let path):
            "Cannot find the phone daemon at \(path)."
        case .launchctl(let command, let status, let output):
            "launchctl \(command) failed with status \(status): \(output)"
        }
    }
}

/// Runs the phone daemon as a per-user launchd job, so phones stay connected while the app is closed.
public struct PhoneAgent: Sendable {
    public struct CommandResult: Sendable {
        public let status: Int32
        public let output: String

        public init(status: Int32, output: String) {
            self.status = status
            self.output = output
        }
    }

    public enum Status: Equatable, Sendable {
        case running(pid: Int32)
        /// launchd knows the job, but its process is not running.
        case stopped
        case notLoaded
    }

    /// Runs launchctl with the given arguments.
    public typealias Runner = @Sendable ([String]) throws -> CommandResult

    public static let label = DoriDock.bundleIdentifier + ".phone"

    /// "No such process" and "Could not find service": the job is not loaded.
    private static let notLoadedStatuses: Set<Int32> = [3, 113]

    private let paths: DockPaths
    private let phone: PhonePaths
    private let bundle: URL
    private let launchAgents: URL
    private let uid: uid_t
    private let defaultHome: URL
    private let runner: Runner

    public init(paths: DockPaths, bundle: URL) {
        let home = Self.accountHome()
        self.init(
            paths: paths, bundle: bundle,
            launchAgents: home.appendingPathComponent("Library/LaunchAgents", isDirectory: true),
            uid: getuid(), defaultHome: home, runner: Self.launchctl
        )
    }

    public init(
        paths: DockPaths, bundle: URL, launchAgents: URL, uid: uid_t, defaultHome: URL, runner: @escaping Runner
    ) {
        self.paths = paths
        phone = PhonePaths(paths: paths)
        self.bundle = bundle
        self.launchAgents = launchAgents
        self.uid = uid
        self.defaultHome = defaultHome
        self.runner = runner
    }

    /// Writes the job and (re)starts it. Also turns the daemon back on after an uninstall.
    public func install() throws {
        try requireDefaultRoot()
        guard hasDaemon else { throw PhoneAgentError.daemonMissing(daemon.path) }
        try withHomeLock {
            try loadJob()
            try removeIfPresent(phone.disabled)
        }
    }

    private func loadJob() throws {
        let manager = FileManager.default
        let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        try manager.createDirectory(at: phone.logsDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: launchAgents, withIntermediateDirectories: true)
        let previous: Data?
        do { previous = try Data(contentsOf: plist) }
        catch CocoaError.fileReadNoSuchFile { previous = nil }
        try data.write(to: plist, options: .atomic)
        do {
            try bootout()
            try launchctlChecked(["bootstrap", domain, plist.path])
        } catch {
            if let previous {
                try previous.write(to: plist, options: .atomic)
            } else {
                try removeIfPresent(plist)
            }
            throw error
        }
    }

    /// Installs a missing or changed job at app launch. Does nothing for a custom data root, a build without
    /// the daemon, or a daemon the user turned off. Returns whether it installed.
    @discardableResult
    public func installIfNeeded() throws -> Bool {
        guard usesDefaultRoot, hasDaemon else { return false }
        return try withHomeLock {
            guard !FileManager.default.fileExists(atPath: phone.disabled.path) else { return false }
            if isJobCurrent, try loadedJob()?.contains("\tprogram = \(daemon.path)") == true { return false }
            try loadJob()
            return true
        }
    }

    /// Stops the daemon and keeps it off until `install()`. `purge` also deletes its data, including pairings
    /// and the files exchanged with phones.
    public func uninstall(purge: Bool) throws {
        try requireDefaultRoot()
        try withHomeLock { try disable(purge: purge) }
    }

    private func disable(purge: Bool) throws {
        try Data().write(to: phone.disabled)
        try bootout()
        try removeIfPresent(plist)
        guard purge else { return }
        let manager = FileManager.default
        for name in try manager.contentsOfDirectory(atPath: phone.home.path)
        where name != phone.disabled.lastPathComponent {
            try manager.removeItem(at: phone.home.appendingPathComponent(name))
        }
    }

    public func status() throws -> Status {
        guard let fields = try loadedJob() else { return .notLoaded }
        // The job's own fields have one leading tab; nested sections have more.
        let pid = fields
            .first { $0.hasPrefix("\tpid = ") }
            .flatMap { Int32($0.dropFirst("\tpid = ".count)) }
        return pid.map { .running(pid: $0) } ?? .stopped
    }

    private func loadedJob() throws -> [String]? {
        let result = try runner(["print", service])
        if Self.notLoadedStatuses.contains(result.status) { return nil }
        guard result.status == 0 else {
            throw PhoneAgentError.launchctl(command: "print", status: result.status, output: result.output)
        }
        return result.output.split(whereSeparator: \.isNewline).map(String.init)
    }

    private var domain: String { "gui/\(uid)" }
    private var service: String { "\(domain)/\(Self.label)" }
    private var plist: URL { launchAgents.appendingPathComponent("\(Self.label).plist") }
    private var binaries: URL { bundle.appendingPathComponent("Contents/Resources/bin", isDirectory: true) }
    private var daemon: URL { binaries.appendingPathComponent("dori-dock-phone") }
    private var hasDaemon: Bool { FileManager.default.isExecutableFile(atPath: daemon.path) }

    /// Install and uninstall only manage the account's real dock root, never a scratch `DORI_DOCK_HOME`.
    public var usesDefaultRoot: Bool {
        let standard = DockPaths(environment: [:], homeDirectory: defaultHome.path)
        return paths.root.standardizedFileURL.path == standard.root.standardizedFileURL.path
    }

    private var job: [String: Any] {
        [
            "Label": Self.label,
            "ProgramArguments": [
                daemon.path, "--home", phone.home.path,
                "--dock-bin", binaries.appendingPathComponent("dori-dock").path,
            ],
            "RunAtLoad": true,
            "KeepAlive": ["PathState": [daemon.path: true]],
            "AssociatedBundleIdentifiers": [DoriDock.bundleIdentifier],
            "StandardOutPath": phone.outputLog.path,
            "StandardErrorPath": phone.errorLog.path,
            "EnvironmentVariables": ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"],
        ]
    }

    /// An unreadable job counts as changed, so it gets replaced.
    private var isJobCurrent: Bool {
        guard let data = FileManager.default.contents(atPath: plist.path),
              let installed = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary
        else { return false }
        return installed == job as NSDictionary
    }

    private func requireDefaultRoot() throws {
        guard usesDefaultRoot else { throw PhoneAgentError.scratchRoot(paths.root.path) }
    }

    // The directory itself survives purge, so every process locks the same inode.
    private func withHomeLock<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: phone.home, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open(phone.home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0, fchmod(fd, 0o700) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return try body()
    }

    private func bootout() throws {
        try launchctlChecked(["bootout", service], allowing: Self.notLoadedStatuses)
    }

    private func launchctlChecked(_ arguments: [String], allowing allowed: Set<Int32> = []) throws {
        let result = try runner(arguments)
        guard result.status == 0 || allowed.contains(result.status) else {
            throw PhoneAgentError.launchctl(command: arguments[0], status: result.status, output: result.output)
        }
    }

    private func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile {}
    }

    /// The account's real home. `NSHomeDirectory()` follows `CFFIXED_USER_HOME`, but launchd jobs belong to the
    /// account, so a redirected home must count as a scratch root.
    private static func accountHome() -> URL {
        guard let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir else {
            return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }
        return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
    }

    private static func launchctl(_ arguments: [String]) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = try pipe.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return CommandResult(
            status: process.terminationStatus,
            output: String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
