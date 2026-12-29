import Darwin
import Foundation

struct ProfileCredentialFile: Sendable {
    let paths: DockPaths
    let profileId: String
    let folder: String
    let prefixes: [String: [String]]
    let unavailable: any Error
    let invalidToken: any Error
    private let file = "credentials.json"

    func validate(_ token: String, kind: String) throws {
        guard let allowed = prefixes[kind] else { throw unavailable }
        guard allowed.contains(where: { token.hasPrefix($0) && token.count > $0.count }),
              token.utf8.allSatisfy({ (33...126).contains($0) }) else { throw invalidToken }
    }

    func snapshot() throws -> [String: String] {
        try withDirectory(create: false, readTokens) ?? [:]
    }

    private func withDirectory<T>(create: Bool, _ body: (Int32) throws -> T) throws -> T? {
        guard profileId.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil,
              folder.wholeMatch(of: /[a-z]+/) != nil else { throw unavailable }
        let profile = paths.profileDirectory(profileId)
        if create { try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true) }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let parent = open(profile.path, flags)
        if parent < 0, !create, errno == ENOENT { return nil }
        guard parent >= 0 else { throw unavailable }
        defer { close(parent) }
        if create, mkdirat(parent, folder, 0o700) != 0, errno != EEXIST { throw unavailable }
        let dir = openat(parent, folder, flags)
        if dir < 0, !create, errno == ENOENT { return nil }
        guard dir >= 0 else { throw unavailable }
        defer { close(dir) }
        guard flock(dir, create ? LOCK_EX : LOCK_SH) == 0, fchmod(dir, 0o700) == 0 else {
            throw unavailable
        }
        return try body(dir)
    }

    private func readTokens(_ dir: Int32) throws -> [String: String] {
        let fd = openat(dir, file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return [:] }
        guard fd >= 0 else { throw unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), fchmod(fd, 0o600) == 0 else { throw unavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.readToEnd(),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw unavailable
        }
        for (key, value) in values {
            try validate(value, kind: key)
        }
        return values
    }

    /// Runs `body` while holding the exclusive credential lock that `set` takes.
    func locked<T>(_ body: () throws -> T) throws -> T {
        guard let result = try withDirectory(create: true, { _ in try body() }) else { throw unavailable }
        return result
    }

    /// `precondition` runs under the credential lock before anything is written; throwing skips the write.
    func set(_ token: String?, kind: String, deleteEmpty: Bool = false,
             precondition: () throws -> Void = {}, commit: () throws -> Void = {}) throws {
        if let token { try validate(token, kind: kind) }
        // Lock the directory, not the inode replaced by renameat.
        _ = try withDirectory(create: true) { dir in
            try precondition()
            let original = try readTokens(dir)
            var values = original
            values[kind] = token
            try replace(values, in: dir, deleteEmpty: deleteEmpty)
            do { try commit() }
            catch {
                try replace(original, in: dir, deleteEmpty: deleteEmpty)
                throw error
            }
        }
    }

    private func replace(_ values: [String: String], in dir: Int32, deleteEmpty: Bool) throws {
        if deleteEmpty, values.isEmpty {
            guard unlinkat(dir, file, 0) == 0 || errno == ENOENT else { throw unavailable }
            return
        }
        let temporary = UUID().uuidString
        let fd = openat(dir, temporary, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw unavailable }
        defer { close(fd); unlinkat(dir, temporary, 0) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        try handle.write(contentsOf: JSONEncoder().encode(values))
        guard renameat(dir, temporary, dir, file) == 0 else { throw unavailable }
    }
}
