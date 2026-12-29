import Foundation

public protocol GitHubTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

private struct GitHubWebTransport: GitHubTransport {
    private let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.connection }
        return (data, http)
    }
}

public enum GitHubError: LocalizedError, Equatable, Sendable {
    case connection, unauthorized, forbidden(reset: Int?), rateLimited(reset: Int?)
    case notFound, http(Int), decoding, identityMismatch

    public var errorDescription: String? {
        switch self {
        case .connection: "GitHub connection failed."
        case .unauthorized: "GitHub rejected the token."
        case .forbidden: "GitHub access denied."
        case .rateLimited: "GitHub rate limit reached."
        case .notFound: "GitHub resource not found."
        case .http(let status): "GitHub returned HTTP \(status)."
        case .decoding: "Invalid GitHub response."
        case .identityMismatch: "GitHub login does not match the expected account."
        }
    }
}

struct GitHubUser: Decodable, Sendable {
    let login: String
    let id: Int
}

struct GitHubPull: Decodable, Sendable {
    struct Actor: Decodable { let login: String }
    struct Head: Decodable { let sha: String }

    let number: Int
    let title, htmlUrl, state: String
    let mergedAt: String?
    let draft: Bool
    let user: Actor?
    let head: Head
    let updatedAt, createdAt: String
    let requestedReviewers: [Actor]
}

enum GitHubPullPage: Sendable {
    case notModified
    case items([GitHubPull], etag: String?)
}

struct GitHubAPI: Sendable, CustomStringConvertible {
    private let token: String
    private let transport: any GitHubTransport
    private let base: String

    var description: String { "GitHubAPI" }

    init(token: String, transport: (any GitHubTransport)? = nil,
         base: String = ProcessInfo.processInfo.environment["DORI_DOCK_GITHUB_API"] ?? "https://api.github.com/") {
        self.token = token
        self.transport = transport ?? GitHubWebTransport()
        self.base = base
    }

    func user() async throws -> GitHubUser {
        let (data, _) = try await get("user")
        let user: GitHubUser = try decode(data)
        guard !user.login.isEmpty, !SlackContent.containsToken(user.login),
              !user.login.contains(token), !user.login.contains(where: \.isWhitespace) else {
            throw GitHubError.decoding
        }
        return user
    }

    func pulls(owner: String, repo: String, etag: String? = nil) async throws -> GitHubPullPage {
        guard [owner, repo].allSatisfy({
            $0 != "." && $0 != ".." && $0.wholeMatch(of: /[A-Za-z0-9_.-]+/) != nil
        }) else { throw GitHubError.connection }
        let (data, response) = try await get("repos/\(owner)/\(repo)/pulls", query: [
            URLQueryItem(name: "state", value: "all"),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "direction", value: "desc"),
            URLQueryItem(name: "per_page", value: "50")
        ], etag: etag)
        if response.statusCode == 304 { return .notModified }
        return try .items(decode(data), etag: response.value(forHTTPHeaderField: "ETag"))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(T.self, from: data) }
        catch { throw GitHubError.decoding }
    }

    private func get(_ path: String, query: [URLQueryItem] = [], etag: String? = nil)
        async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: base, encodingInvalidCharacters: false)?.appendingPathComponent(path),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)) else {
            throw GitHubError.connection
        }
        var request = URLRequest(url: query.isEmpty ? url : url.appending(queryItems: query), timeoutInterval: 30)
        request.httpMethod = "GET"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("dori-dock", forHTTPHeaderField: "User-Agent")
        request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        let result: (Data, HTTPURLResponse)
        do { result = try await transport.send(request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw GitHubError.connection }
        let response = result.1
        let reset = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Int.init)
        switch response.statusCode {
        case 200..<300: return result
        case 304 where !query.isEmpty: return result
        case 401: throw GitHubError.unauthorized
        case 403 where response.value(forHTTPHeaderField: "X-RateLimit-Remaining") != "0"
            && response.value(forHTTPHeaderField: "Retry-After") == nil:
            throw GitHubError.forbidden(reset: reset)
        case 403, 429: throw GitHubError.rateLimited(reset: reset)
        case 404: throw GitHubError.notFound
        default: throw GitHubError.http(response.statusCode)
        }
    }
}
