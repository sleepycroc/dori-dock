import Darwin
import Foundation

public struct SlackCredentialStore: Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case bot, app, user

        fileprivate var prefix: String {
            switch self {
            case .bot: "xoxb-"
            case .app: "xapp-"
            case .user: "xoxp-"
            }
        }
    }

    public enum Failure: LocalizedError {
        case invalidToken, unavailable

        public var errorDescription: String? {
            switch self {
            case .invalidToken: "Invalid token for this Slack token kind."
            case .unavailable: "Cannot access private Slack credentials."
            }
        }
    }

    private let paths: DockPaths
    private let profileId: String
    private let file = "credentials.json"

    public init(paths: DockPaths = DockPaths(), profileId: String) {
        self.paths = paths
        self.profileId = profileId
    }

    public func save(kind: Kind, token: String) throws {
        try validate(token, kind: kind)
        try update { $0[kind.rawValue] = token }
    }

    public func remove(kind: Kind) throws {
        try update { $0[kind.rawValue] = nil }
    }

    public func load(kind: Kind) throws -> String? {
        try snapshot()[kind.rawValue]
    }

    public func hasToken(kind: Kind) throws -> Bool {
        try load(kind: kind) != nil
    }

    private func validate(_ token: String, kind: Kind) throws {
        guard token.hasPrefix(kind.prefix), token.count > kind.prefix.count,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Failure.invalidToken }
    }

    func snapshot() throws -> [String: String] {
        try withDirectory(create: false, readTokens) ?? [:]
    }

    private func withDirectory<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T? {
        guard profileId.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil else { throw Failure.unavailable }
        let profile = paths.profileDirectory(profileId)
        if create { try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true) }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let parent = open(profile.path, flags)
        if parent < 0, !create, errno == ENOENT { return nil }
        guard parent >= 0 else { throw Failure.unavailable }
        defer { close(parent) }
        if create, mkdirat(parent, "slack", 0o700) != 0, errno != EEXIST { throw Failure.unavailable }
        let dir = openat(parent, "slack", flags)
        if dir < 0, !create, errno == ENOENT { return nil }
        guard dir >= 0 else { throw Failure.unavailable }
        defer { close(dir) }
        guard flock(dir, create ? LOCK_EX : LOCK_SH) == 0, fchmod(dir, 0o700) == 0 else {
            throw Failure.unavailable
        }
        return try body(dir)
    }

    private func readTokens(_ dir: Int32) throws -> [String: String] {
        let fd = openat(dir, file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return [:] }
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), fchmod(fd, 0o600) == 0 else { throw Failure.unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.readToEnd(),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw Failure.unavailable
        }
        for (key, value) in values {
            guard let kind = Kind(rawValue: key) else { throw Failure.unavailable }
            try validate(value, kind: kind)
        }
        return values
    }

    private func update(_ edit: (inout [String: String]) -> Void) throws {
        // Lock the directory, not the inode replaced by renameat.
        _ = try withDirectory(create: true) { dir in
            var values = try readTokens(dir)
            edit(&values)
            let temporary = UUID().uuidString
            let fd = openat(dir, temporary, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw Failure.unavailable }
            defer { close(fd); unlinkat(dir, temporary, 0) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            try handle.write(contentsOf: JSONEncoder().encode(values))
            guard renameat(dir, temporary, dir, file) == 0 else { throw Failure.unavailable }
        }
    }
}
