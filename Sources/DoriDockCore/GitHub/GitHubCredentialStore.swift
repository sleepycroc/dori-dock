import Foundation

public struct GitHubCredentialStore: Sendable {
    public enum Failure: LocalizedError, Equatable, Sendable {
        case invalidToken, unavailable

        public var errorDescription: String? {
            switch self {
            case .invalidToken: "Invalid GitHub token."
            case .unavailable: "Cannot access private GitHub credentials."
            }
        }
    }

    static let prefixes = ["ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_"]
    private let file: ProfileCredentialFile

    init(paths: DockPaths, profileId: String) {
        file = ProfileCredentialFile(
            paths: paths, profileId: profileId, folder: "github", prefixes: ["token": Self.prefixes],
            unavailable: Failure.unavailable, invalidToken: Failure.invalidToken
        )
    }

    func validate(_ token: String) throws {
        try file.validate(token, kind: "token")
    }

    func load() throws -> String? {
        try file.snapshot()["token"]
    }

    func replace(_ token: String?, precondition: () throws -> Void = {}, commit: () throws -> Void) throws {
        try file.set(token, kind: "token", deleteEmpty: true, precondition: precondition, commit: commit)
    }

    func locked<T>(_ body: () throws -> T) throws -> T {
        try file.locked(body)
    }
}
