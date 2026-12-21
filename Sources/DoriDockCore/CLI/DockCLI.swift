import Foundation

public struct CLIResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    fileprivate static func success(_ output: String = "") -> Self {
        Self(exitCode: 0, stdout: output, stderr: "")
    }

    fileprivate static func failure(_ message: String, code: Int32 = 1) -> Self {
        let line = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        return Self(exitCode: code, stdout: "", stderr: "dori-dock: \(line)")
    }
}

public struct DockCLI: Sendable {
    private let paths: DockPaths
    private let executable: URL?

    public init(paths: DockPaths = DockPaths(), executable: URL? = Bundle.main.executableURL) {
        self.paths = paths
        self.executable = executable
    }

    /// Arguments exclude argv[0]. The caller writes each nonempty stream with a trailing newline.
    public func run(_ arguments: [String]) -> CLIResult {
        switch arguments {
        case [], ["--help"], ["-h"], ["help"]: return .success(Command.help)
        case ["--version"]: return .success(DoriDock.version)
        default: break
        }
        do {
            let (id, command) = try Command.parse(arguments)
            let settings = SettingsStore(paths: paths, locations: .init())
            let configuration = try settings.load()
            try settings.validate(configuration)
            guard let profile = configuration.profiles.first(where: { $0.id == id }) else {
                throw SettingsValidationError.unknownProfile(id)
            }
            func service() throws -> ThreadService {
                try ThreadService(profile: profile, paths: paths)
            }
            switch command {
            case let .reply(thread, text, key):
                try service().reply(threadId: thread, text: text, laneKey: key)
            case let .done(thread, text, key):
                try service().done(threadId: thread, text: text, laneKey: key)
            case let .rename(thread, title):
                try service().rename(threadId: thread, title: title)
            case let .send(thread, text):
                return .success(try service().send(text: text, source: .cli, threadId: thread))
            case .hooks, .instructions:
                guard let cliPath = executable?.absoluteURL.resolvingSymlinksInPath().path else {
                    return .failure("Cannot locate the running executable")
                }
                guard case .hooks(let write) = command else {
                    return .success(LeadInstructions.generate(profile: profile, paths: paths, cliPath: cliPath))
                }
                let installer = HookInstaller(profile: profile, cliPath: cliPath)
                if write {
                    return .success(try installer.install()?.path ?? "")
                }
                // Only print the hook fragment, not unrelated (potentially private) config values.
                let hooks = ["threadReply": installer.threadReply, "threadDone": installer.threadDone]
                let data = try JSONSerialization.data(
                    withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                )
                return .success(String(decoding: data, as: UTF8.self))
            }
            return .success()
        } catch let error as UsageError {
            return .failure(error.message, code: 64)
        } catch ThreadServiceError.invalidThread(let reference) {
            return .failure("Invalid thread reference '\(reference)'", code: 64)
        } catch ThreadStoreError.missingThread(let id) {
            return .failure("Thread '\(id)' does not exist")
        } catch HookInstallError.invalidConfig {
            return .failure("Dori config must be a JSON object")
        } catch HookInstallError.invalidHooks {
            return .failure("Dori config hooks must be a JSON object")
        } catch {
            return .failure(String(describing: error))
        }
    }
}
