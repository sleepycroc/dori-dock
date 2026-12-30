import Foundation

public struct CLIResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    static func success(_ output: String = "") -> Self {
        Self(exitCode: 0, stdout: output, stderr: "")
    }

    static func failure(_ message: String, code: Int32 = 1) -> Self {
        let line = message.split(whereSeparator: \.isNewline).joined(separator: " ")
        return Self(exitCode: code, stdout: "", stderr: "dori-dock: \(line)")
    }
}

public struct DockCLI: Sendable {
    private let paths: DockPaths
    private let executable: URL?
    private let omo: OmoClient

    public init(
        paths: DockPaths = DockPaths(), executable: URL? = Bundle.main.executableURL, omo: OmoClient = OmoClient()
    ) {
        self.paths = paths
        self.executable = executable
        self.omo = omo
    }

    /// Arguments exclude argv[0]. The caller writes each nonempty stream with a trailing newline.
    public func execute(_ arguments: [String], api: SlackAPI = SlackAPI(),
                        githubTransport: (any GitHubTransport)? = nil,
                        stdin: @Sendable () -> String? = { readLine() },
                        emit: @Sendable (String) -> Void = { _ in }) async -> CLIResult {
        if arguments.first == "github" {
            do {
                let command = try GitHubCommand(arguments.dropFirst())
                return try await command.run(paths: paths, transport: githubTransport, omo: omo, stdin: stdin)
            } catch let error as UsageError {
                return .failure(error.message, code: 64)
            } catch let error as GitHubError {
                return .failure(error.localizedDescription)
            } catch let error as GitHubCredentialStore.Failure {
                return .failure(error.localizedDescription)
            } catch SettingsValidationError.sharedGitHubLogin {
                return .failure(SettingsValidationError.sharedGitHubLogin.description)
            } catch {
                return .failure("GitHub operation failed.")
            }
        }
        guard arguments.first == "slack" else { return run(arguments, emit: emit) }
        do {
            let command = try SlackCommand(arguments.dropFirst())
            return try await command.run(paths: paths, api: api, omo: omo)
        } catch SlackCredentialStore.Failure.invalidToken {
            return .failure(SlackCredentialStore.Failure.invalidToken.localizedDescription, code: 64)
        } catch ThreadServiceError.invalidThread, ThreadStoreError.missingThread {
            return .failure("Expected a Slack-linked thread.", code: 64)
        } catch {
            return .failure(SlackError.report(error), code: error is UsageError ? 64 : 1)
        }
    }

    /// `inbound` without `--once` does not return until it fails; it passes each new line to `emit`.
    public func run(_ arguments: [String], emit: (String) -> Void = { _ in }) -> CLIResult {
        switch arguments {
        case [], ["--help"], ["-h"], ["help"]: return .success(Command.help)
        case ["--version"]: return .success(DoriDock.version)
        default: break
        }
        if arguments.first == "api" {
            do {
                return .success(try APICommand(arguments.dropFirst()).run(paths: paths, omo: omo, emit: emit))
            } catch {
                return APIOutput.failure(error, fallback: runtimeMessage(error))
            }
        }
        do {
            if arguments.first == "phone" {
                return .success(try PhoneCommand(Array(arguments.dropFirst())).run(paths: paths, executable: executable))
            }
            if let name = arguments.first, ["rule", "view", "status", "thread"].contains(name) {
                return try BlockCommand(arguments).run(paths: paths)
            }
            let (id, command) = try Command.parse(arguments)
            let settings = SettingsStore(paths: paths, locations: .init())
            let configuration = try settings.load()
            try settings.validate(configuration)
            guard let profile = configuration.profiles.first(where: { $0.id == id }) else {
                throw SettingsValidationError.unknownProfile(id)
            }
            func service() throws -> ThreadService {
                try ThreadService(profile: profile, paths: paths, omo: omo)
            }
            switch command {
            case .reply("none", _, _, _), .done("none", _, _), .rename("none", _), .send("none", _),
                 .history("none", _):
                return CLIResult(exitCode: 0, stdout: "", stderr: "dori-dock: skipping lane with no thread")
            case let .reply(thread, text, title, key):
                let threads = try service()
                try threads.reply(threadId: thread, text: text, laneKey: key)
                if let title { try threads.rename(threadId: thread, title: title) }
            case let .done(thread, text, key):
                try service().done(threadId: thread, text: text, laneKey: key)
            case let .rename(thread, title):
                try service().rename(threadId: thread, title: title)
            case let .send(thread, text):
                return .success(try service().send(text: text, source: .cli, threadId: thread))
            case let .history(thread, limit):
                let messages = try service().history(threadId: thread, limit: limit)
                return .success(try messages.map(historyLine).joined(separator: "\n"))
            case .inbound(let once):
                if case .omoThread = profile.delivery {
                    throw UsageError(message: "inbound needs a profile that delivers through its inbound file")
                }
                let follower = InboundFollower(paths: paths, profileId: profile.id)
                if once { return .success(try follower.poll().joined(separator: "\n")) }
                while true {
                    try follower.poll().forEach(emit)
                    Thread.sleep(forTimeInterval: 1)
                }
            case .hooks, .instructions:
                guard let cliPath = executable?.absoluteURL.resolvingSymlinksInPath().path else {
                    return .failure("Cannot locate the running executable")
                }
                guard case .hooks(let write) = command else {
                    return .success(LeadInstructions.generate(profile: profile, cliPath: cliPath))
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
        } catch let error as PhoneAgentError {
            return .failure(error.description)
        } catch let error as PhoneAdminError {
            return .failure(error.localizedDescription)
        } catch is BlockValidationError {
            return .failure(BlockCommand.invalid.message, code: 64)
        } catch ThreadServiceError.invalidThread(let reference) {
            return .failure("Invalid thread reference '\(reference)'", code: 64)
        } catch ThreadServiceError.emptyText {
            return .failure("Message or title must not be empty", code: 64)
        } catch {
            return .failure(runtimeMessage(error))
        }
    }

    private func historyLine(_ message: DockMessage) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let json = String(decoding: try encoder.encode(message.text), as: UTF8.self)
        let suffix = message.laneKey.map { " lane=\($0)" } ?? ""
        return "\(message.createdAt.ISO8601Format()) \(message.role.rawValue) \(json)\(suffix)"
    }

    private func runtimeMessage(_ error: Error) -> String {
        switch error {
        case let validation as SettingsValidationError: validation.description
        case let omo as OmoError: omo.description
        case is DecodingError: "Cannot decode settings at \(paths.settingsFile.path)"
        case let location as ProfileLocationError: location.description
        case let store as ThreadStoreError:
            switch store {
            case .invalidProfileId: "Invalid profile ID for thread storage"
            case .missingThread(let id): "Thread '\(id)' does not exist"
            case .missingMessage(let id): "Message '\(id)' does not exist in this thread"
            case .sqlite(_, let message): "Thread database error: \(message)"
            case .walUnavailable: "Cannot enable write-ahead logging for the thread database"
            case .invalidRow: "Cannot read a record in the thread database"
            case .unsupportedSchema(let version): "Unsupported thread database version \(version)"
            }
        case let inbound as InboundError:
            switch inbound {
            case .invalidIdentifier(let id): "Invalid inbound identifier '\(id)'"
            case .invalidOwnerMessage: "Only owner messages can be sent to Dori"
            case .openFailed(let code): "Cannot open the inbound log (errno \(code))"
            case .lockFailed(let code): "Cannot lock the inbound log (errno \(code))"
            }
        case InboundFollowError.corruptOffset(let file): "Inbound offset file \(file.path) does not hold a byte offset"
        case HookInstallError.invalidConfig: "Dori config must be a JSON object"
        case HookInstallError.invalidHooks: "Dori config hooks must be a JSON object"
        case let file as CocoaError: file.localizedDescription
        default: "Could not complete the command"
        }
    }
}
