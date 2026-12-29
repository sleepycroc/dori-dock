import Foundation

public protocol SlackTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

private struct WebTransport: SlackTransport {
    private let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SlackError.invalidResponse }
        return (data, http)
    }
}

enum SlackError: LocalizedError, Equatable {
    case api(String), invalidResponse, connection, identityMismatch
    case inactiveMember, groupScope

    var errorDescription: String? {
        switch self {
        case .api(let code): "Slack: \(code)"
        case .invalidResponse: "Invalid Slack response."
        case .connection: "Slack connection failed."
        case .identityMismatch: "Slack workspace or app does not match this profile."
        case .inactiveMember: "Choose an active human member of this Slack workspace."
        case .groupScope: "Slack missing_scope: apply the updated manifest with usergroups:read and reinstall the app."
        }
    }

    static func report(_ error: Error) -> String {
        switch error {
        case let slack as SlackError: slack.localizedDescription
        case let usage as UsageError: usage.message
        case let failure as SlackCredentialStore.Failure: failure.localizedDescription
        case SettingsValidationError.sharedSlackApp: SettingsValidationError.sharedSlackApp.description
        default: "Slack operation failed."
        }
    }
}

struct SlackIdentity: Decodable {
    let teamId, team, userId, user, apiAppId, appId, botId: String?
}

struct SlackUser: Decodable {
    struct Profile: Decodable {
        let displayName, realName, apiAppId: String?
    }
    let id, name, realName, teamId: String?
    let isBot, deleted, isRestricted, isUltraRestricted, isStranger: Bool?
    let profile: Profile?

    var label: String? {
        [profile?.displayName, realName, profile?.realName, name].compactMap { $0 }.first { !$0.isEmpty }
    }
}

struct SlackChannel: Decodable {
    let id: String
    let name: String?
    let isMember, isIm, isMpim: Bool?
    var isPrivate: Bool?
    var direct: Bool { isIm == true || id.hasPrefix("D") }
}

struct SlackEvent: Decodable {
    struct BotProfile: Decodable { let appId, name: String? }
    let botProfile: BotProfile?
    let appId, username: String?
    let type, subtype, channel, channelType, user, botId, text, ts, threadTs: String?
}

private struct Page<Item: Decodable>: Decodable {
    struct Metadata: Decodable { let nextCursor: String? }
    let responseMetadata: Metadata?
    let channels, messages: [Item]?
}

public struct SlackAPI: Sendable {
    private let transport: any SlackTransport
    private let base: String

    public init(transport: (any SlackTransport)? = nil) {
        self.transport = transport ?? WebTransport()
        base = ProcessInfo.processInfo.environment["DORI_DOCK_SLACK_API"] ?? "https://slack.com/api/"
    }

    private struct Result: Decodable { let ok: Bool; let error: String? }

    private func call<T: Decodable>(_ method: String, _ token: String, _ fields: [String: String] = [:]) async throws -> T {
        guard let url = URL(string: base)?.appendingPathComponent(method),
              url.scheme == "https" || (url.scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host)) else {
            throw SlackError.connection
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        switch method {
        case "chat.postMessage", "chat.update", "reactions.add", "conversations.open", "conversations.join":
            request.httpMethod = "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(fields)
        case "apps.connections.open", "auth.test":
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data()
        default:
            request.url = url.appending(queryItems: fields.map { URLQueryItem(name: $0.key, value: $0.value) })
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        for attempt in 0...1 {
            try Task.checkCancellation()
            let (data, response) = try await transport.send(request)
            // A gateway failure can follow a successful write, even with a JSON error body.
            if method == "chat.postMessage" {
                guard response.statusCode < 500 else { throw SlackError.invalidResponse }
                if response.statusCode == 429, (try? decoder.decode(Result.self, from: data))?.ok != false {
                    throw SlackError.invalidResponse
                }
            }
            if response.statusCode == 429 {
                guard attempt == 0 else { throw SlackError.api("ratelimited") }
                let seconds = Int(response.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 1
                guard (0...86400).contains(seconds) else { throw SlackError.api("ratelimited") }
                try await Task.sleep(for: .seconds(seconds))
                continue
            }
            guard let result = try? decoder.decode(Result.self, from: data) else { throw SlackError.invalidResponse }
            guard result.ok else {
                guard let code = result.error, code.wholeMatch(of: /[a-z][a-z0-9_]{0,80}/) != nil else {
                    throw SlackError.invalidResponse
                }
                throw SlackError.api(code)
            }
            guard (200..<300).contains(response.statusCode), let value = try? decoder.decode(T.self, from: data) else {
                throw SlackError.invalidResponse
            }
            return value
        }
        throw SlackError.connection
    }

    func authTest(_ token: String) async throws -> SlackIdentity {
        try await call("auth.test", token)
    }

    func open(_ token: String) async throws -> URL {
        struct Connection: Decodable { let url: URL }
        let connection: Connection = try await call("apps.connections.open", token)
        let url = connection.url
        guard url.scheme == "wss" || (url.scheme == "ws" && ["127.0.0.1", "localhost"].contains(url.host)) else {
            throw SlackError.invalidResponse
        }
        return url
    }

    func react(channel: String, ts: String, name: String, token: String) async throws {
        do {
            let _: Result = try await call("reactions.add", token, ["channel": channel, "timestamp": ts, "name": name])
        } catch SlackError.api("already_reacted") { return }
    }

    func post(_ text: String, in link: SlackThread, token: String) async throws -> String {
        try await post(text, channel: link.channelId, threadTs: link.threadTs, token: token)
    }

    func post(_ text: String, channel: String, threadTs: String?, token: String) async throws -> String {
        struct Posted: Decodable { let ts: String }
        var fields = ["channel": channel, "text": text]
        fields["thread_ts"] = threadTs
        let posted: Posted = try await call("chat.postMessage", token, fields)
        guard posted.ts.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil else { throw SlackError.invalidResponse }
        return posted.ts
    }

    func update(channel: String, ts: String, text: String, token: String) async throws {
        let _: Result = try await call("chat.update", token, ["channel": channel, "ts": ts, "text": text])
    }

    func openDirect(user: String, token: String) async throws -> String {
        struct Response: Decodable { let channel: SlackChannel }
        let result: Response = try await call("conversations.open", token, ["users": user])
        guard result.channel.id.wholeMatch(of: /D[A-Z0-9]+/) != nil else { throw SlackError.invalidResponse }
        return result.channel.id
    }

    func join(channel: String, token: String) async throws {
        struct Response: Decodable { let channel: SlackChannel }
        let result: Response = try await call("conversations.join", token, ["channel": channel])
        guard result.channel.id == channel else { throw SlackError.invalidResponse }
    }

    func permalink(channel: String, ts: String, token: String) async throws -> String {
        struct Link: Decodable { let permalink: String }
        let link: Link = try await call("chat.getPermalink", token, ["channel": channel, "message_ts": ts])
        return link.permalink
    }

    func user(_ id: String, token: String) async throws -> SlackUser {
        struct Response: Decodable { let user: SlackUser }
        let result: Response = try await call("users.info", token, ["user": id])
        return result.user
    }

    func channel(_ id: String, token: String) async throws -> SlackChannel {
        struct Response: Decodable { let channel: SlackChannel }
        let result: Response = try await call("conversations.info", token, ["channel": id])
        return result.channel
    }

    func groups(for member: String, token: String) async throws -> [SlackUserGroup] {
        struct Entry: Decodable {
            let id, name, handle: String
            let users: [String]?
        }
        struct Response: Decodable { let usergroups: [Entry] }
        do {
            let result: Response = try await call("usergroups.list", token, ["include_users": "true"])
            return result.usergroups.compactMap {
                guard $0.users?.contains(member) == true, $0.id.wholeMatch(of: /S[A-Z0-9]+/) != nil else { return nil }
                return SlackUserGroup(id: $0.id, name: SlackContent.redacted($0.name), handle: SlackContent.redacted($0.handle))
            }
        } catch SlackError.api("missing_scope") {
            throw SlackError.groupScope
        }
    }

    func channels(scope: SlackReadScope, token: String, publicOnly: Bool = false) async throws -> [SlackChannel] {
        let types = publicOnly ? "public_channel" : "public_channel,private_channel" + (scope == .invitedChannelsOnly ? "" : ",im")
        var fields = ["types": types, "limit": "200", "exclude_archived": "true"]
        var result: [SlackChannel] = []
        repeat {
            let page: Page<SlackChannel> = try await call(publicOnly ? "conversations.list" : "users.conversations", token, fields)
            guard let channels = page.channels else { throw SlackError.invalidResponse }
            result += channels
            fields["cursor"] = page.responseMetadata?.nextCursor
        } while fields["cursor"]?.isEmpty == false
        return result
    }

    struct History {
        let channel: String
        var thread: String?
        var oldest: String?
        var limit: Int?
    }

    func history(_ query: History, token: String) async throws -> [SlackEvent] {
        var fields = ["channel": query.channel]
        fields["ts"] = query.thread
        fields["oldest"] = query.oldest
        let method = query.thread == nil ? "conversations.history" : "conversations.replies"
        var result: [SlackEvent] = []
        repeat {
            fields["limit"] = String(min(200, query.limit ?? 200))
            let page: Page<SlackEvent> = try await call(method, token, fields)
            guard let messages = page.messages else { throw SlackError.invalidResponse }
            result += messages
            fields["cursor"] = page.responseMetadata?.nextCursor
            if query.thread == nil, let limit = query.limit, result.count >= limit { break }
        } while fields["cursor"]?.isEmpty == false
        return result.sorted { ($0.ts ?? "") < ($1.ts ?? "") }.suffix(query.limit ?? result.count)
    }
}
