import Foundation

public enum OmoError: Error, Equatable, CustomStringConvertible {
    case executableNotFound
    case timedOut(command: String)
    case failed(command: String, reason: String)
    case unreadableThreadList

    public var description: String {
        switch self {
        case .executableNotFound:
            "Cannot find the omo command. Install omo or add its folder to PATH."
        case .timedOut(let command):
            "omo thread \(command) did not finish within \(Int(OmoClient.timeout)) seconds."
        case .failed(let command, let reason):
            "omo thread \(command) failed: \(reason)"
        case .unreadableThreadList:
            "Cannot read the thread list from omo."
        }
    }
}

public struct OmoThread: Decodable, Equatable, Sendable, Identifiable {
    /// The value `omo thread send` accepts as its target.
    public let thread: String
    public let name: String?
    public let state: String?
    public let cwd: String?

    public var id: String { thread }
}

public struct OmoClient: Sendable {
    public static let timeout: TimeInterval = 30
    private let executable: URL?

    public init(executable: URL?) {
        self.executable = executable
    }

    /// Finds `~/.local/bin/omo`, where omo installs its launcher, then `omo` on PATH.
    /// The launcher applies per-account environment such as `OMO_GPT_ACCOUNT`, and inside an
    /// omo session PATH can start with omo's internal folders, whose `omo` ignores it.
    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory()
    ) {
        let folders = [(homeDirectory as NSString).appendingPathComponent(".local/bin")]
            + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        executable = folders.lazy
            .map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("omo") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// `environment` is added to the environment omo runs with.
    public func send(
        _ text: String, to thread: String, mode: LeadSendMode, idempotencyKey: String,
        environment: [String: String] = [:]
    ) throws {
        // omo's own steer mode needs the id of the running turn; auto steers that turn, or starts one when idle.
        let omoMode = switch mode {
        case .steer: "auto"
        case .followUp: "follow_up"
        }
        _ = try run(
            ["thread", "send", "--all-scope", "--json", "--mode", omoMode,
             "--idempotency-key", idempotencyKey, thread, text],
            command: "send", environment: environment
        )
    }

    public func threads(environment: [String: String] = [:]) throws -> [OmoThread] {
        struct List: Decodable { let threads: [OmoThread] }
        let output = try run(["thread", "list", "--all-scope", "--json"], command: "list", environment: environment)
        guard let list = try? JSONDecoder().decode(List.self, from: output) else {
            throw OmoError.unreadableThreadList
        }
        return list.threads
    }

    private func run(_ arguments: [String], command: String, environment: [String: String]) throws -> Data {
        guard let executable else { throw OmoError.executableNotFound }
        // Files instead of pipes: a full pipe would block omo before it exits.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("dori-dock-omo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stdout = folder.appendingPathComponent("stdout")
        let stderr = folder.appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: stdout.path, contents: nil)
        FileManager.default.createFile(atPath: stderr.path, contents: nil)

        let outputHandle = try FileHandle(forWritingTo: stdout)
        defer { try? outputHandle.close() }
        let errorHandle = try FileHandle(forWritingTo: stderr)
        defer { try? errorHandle.close() }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outputHandle
        process.standardError = errorHandle
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + Self.timeout) == .success else {
            process.terminate()
            throw OmoError.timedOut(command: command)
        }
        let output = try Data(contentsOf: stdout)
        guard process.terminationStatus == 0 else {
            let reason = Self.reason(output: output, errors: try Data(contentsOf: stderr))
            throw OmoError.failed(command: command, reason: reason ?? "exit status \(process.terminationStatus)")
        }
        return output
    }

    /// omo prints `{"kind":"error","error":{"message":...}}` with `--json`; usage errors only reach stderr.
    private static func reason(output: Data, errors: Data) -> String? {
        struct Failure: Decodable {
            struct Detail: Decodable { let message: String }
            let error: Detail
        }
        if let failure = try? JSONDecoder().decode(Failure.self, from: output) { return failure.error.message }
        return String(decoding: errors, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map(String.init)
    }
}
