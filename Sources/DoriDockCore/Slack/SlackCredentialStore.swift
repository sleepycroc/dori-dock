import Foundation

public struct SlackCredentialStore: Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case bot, app, user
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

    private let file: ProfileCredentialFile

    public init(paths: DockPaths = DockPaths(), profileId: String) {
        file = ProfileCredentialFile(
            paths: paths, profileId: profileId, folder: "slack",
            prefixes: ["bot": ["xoxb-"], "app": ["xapp-"], "user": ["xoxp-"]],
            unavailable: Failure.unavailable, invalidToken: Failure.invalidToken
        )
    }

    public func save(kind: Kind, token: String) throws {
        try file.set(token, kind: kind.rawValue)
    }

    public func remove(kind: Kind) throws {
        try file.set(nil, kind: kind.rawValue)
    }

    public func load(kind: Kind) throws -> String? {
        try snapshot()[kind.rawValue]
    }

    public func hasToken(kind: Kind) throws -> Bool {
        try load(kind: kind) != nil
    }

    func snapshot() throws -> [String: String] {
        try file.snapshot()
    }
}
