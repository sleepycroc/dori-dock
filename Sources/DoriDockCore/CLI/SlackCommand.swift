import Foundation

struct SlackCommand {
    private enum Action {
        case reply(SlackService.Reply)
        case done(thread: String, todo: String)
        case read(channel: String, thread: String?, limit: Int)
        case token(SlackCredentialStore.Kind, remove: Bool)
        case policy(String?)
        case mention(String?, [String: String])
        case mode(String?, SlackModeCommand)
        case settings(SlackSettingsCommand)
        case post(SlackService.Publication), edit(String, ThreadStore.PostKey, String), posts(String?, Int)
        case manifest, status, listen
    }

    private let id: String
    private let action: Action

    init(_ arguments: ArraySlice<String>) throws {
        let usage = UsageError(message: "Invalid Slack arguments. See dori-dock --help.")
        guard let name = arguments.first else { throw usage }
        var options: [String: String] = [:]
        var words: [String] = []
        var iterator = arguments.dropFirst().makeIterator()
        while let key = iterator.next() {
            if name == "mode" || name == "settings", !key.hasPrefix("-") {
                words.append(key)
                continue
            }
            guard options[key] == nil else { throw usage }
            switch key {
            case "--remove", "--as-owner", "--clear-rules": options[key] = ""
            case "--dori", "--kind", "--thread", "--channel", "--limit", "--text", "--todo",
                 "--enabled", "--channels", "--channel-reply", "--groups", "--reply", "--lookup",
                 "--handoff", "--draft-needs-ok", "--stay-out", "--answer-once", "--rules",
                 "--name", "--situation", "--when", "--does", "--from-template", "--mode-id", "--draft",
                 "--out", "--file", "--work-type", "--set", "--ts", "--post":
                guard let value = iterator.next(), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !value.hasPrefix("--") || ["--text", "--todo", "--rules", "--when", "--does"].contains(key) else { throw usage }
                options[key] = value
            default: throw usage
            }
        }
        func take(_ key: String) -> String? { options.removeValue(forKey: key) }
        func require(_ key: String) throws -> String {
            guard let value = take(key) else { throw usage }
            return value
        }
        id = try require("--dori")
        switch name {
        case "post":
            action = try .post(.init(thread: require("--thread"), channel: require("--channel"),
                                     text: require("--text"), asOwner: take("--as-owner") != nil))
        case "posts":
            guard let limit = Int(take("--limit") ?? "50"), limit > 0 else { throw usage }
            action = .posts(take("--thread"), limit)
        case "edit":
            let key: ThreadStore.PostKey
            if let id = take("--post") { key = .id(id) }
            else { key = try .location(require("--channel"), require("--ts")) }
            action = try .edit(require("--thread"), key, require("--text"))
        case "settings":
            if words == ["confirm"] { action = try .settings(.confirm(require("--thread"), require("--draft"))) }
            else if !words.isEmpty { throw usage }
            else if let raw = take("--set") { action = try .settings(.set(require("--thread"), raw)) }
            else { action = .settings(.show) }
        case "reply":
            let type = try take("--work-type").map { raw in
                guard let value = SlackWorkType(rawValue: raw) else { throw usage }
                return value
            }
            action = try .reply(.init(thread: require("--thread"), text: require("--text"),
                                      todo: take("--todo"), asOwner: take("--as-owner") != nil, workType: type))
        case "todo-done": action = try .done(thread: require("--thread"), todo: require("--todo"))
        case "read":
            guard let limit = Int(take("--limit") ?? "50"), limit > 0 else { throw usage }
            let thread = take("--thread")
            if let thread, thread.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) == nil { throw usage }
            action = try .read(channel: require("--channel"), thread: thread, limit: limit)
        case "token":
            guard let kind = SlackCredentialStore.Kind(rawValue: try require("--kind")) else { throw usage }
            action = .token(kind, remove: take("--remove") != nil)
        case "status": action = .status
        case "manifest": action = .manifest
        case "policy": action = .policy(take("--thread"))
        case "mode":
            let thread = take("--thread")
            action = try .mode(thread, SlackModeCommand(words, flags: options))
            return
        case "mention":
            let thread = take("--thread")
            action = .mention(thread, options)
            return
        case "listen": action = .listen
        default: throw usage
        }
        guard options.isEmpty else { throw usage }
    }

    func run(paths: DockPaths, api: SlackAPI, omo: OmoClient) async throws -> CLIResult {
        let store = SettingsStore(paths: paths, locations: .init())
        let config = try store.load()
        try store.validate(config)
        guard let profile = config.profiles.first(where: { $0.id == id }), let settings = profile.slack else {
            throw UsageError(message: "Expected a registered profile with Slack attached.")
        }
        func account() throws -> SlackAccount { try SlackAccount(profile: profile, paths: paths) }
        func service() async throws -> SlackService {
            let service = try await SlackService(account: account(), api: api, omo: omo)
            try service.account.bind(service.identity)
            return service
        }
        switch action {
        case .post(let publication): return try await .success(service().publish(publication))
        case .edit(let thread, let key, let text): try await service().edit(thread: thread, key: key, text: text)
        case .posts(let reference, let limit):
            let threads = try ThreadService(profile: profile, paths: paths, omo: omo)
            let thread = try reference.map { try threads.requireThread($0).id }
            let posts = try threads.store.appPosts(thread: thread, limit: limit)
            return try .success(posts.map {
                "\($0.id) \($0.date.ISO8601Format()) \($0.channel) \($0.ts) \(try modeJSON(SlackContent.redacted($0.text)))"
            }.joined(separator: "\n"))
        case .settings(let command): return try await command.run(account: account(), api: api)
        case .token(let kind, let remove):
            let credentials = SlackCredentialStore(paths: paths, profileId: id)
            if remove { try credentials.remove(kind: kind) }
            else {
                guard let token = readLine() else { throw UsageError(message: "Expected a token on stdin.") }
                try credentials.save(kind: kind, token: token)
            }
        case .manifest: return try .success(settings.manifest())
        case .mode(let thread, let command):
            do { return try await command.run(account: account(), api: api, thread: thread) }
            catch let error as SettingsValidationError { throw UsageError(message: error.description) }
        case .mention(let thread, let flags):
            if flags.isEmpty { return try .success(modeJSON(MentionOutput(settings: settings))) }
            let threads = try ThreadService(profile: profile, paths: paths, omo: omo)
            let owner = try OwnerConversation(thread, in: threads, settings: settings)
            return try await account().editMentions(flags, in: owner, api: api)
        case .policy(let thread):
            guard let thread else { return .success(settings.policy) }
            let threads = try ThreadService(profile: profile, paths: paths, omo: omo)
            return try .success(settings.policy(thread: thread, in: threads))
        case .status: return try await .success(account().status(api: api))
        case .reply(let reply): try await service().reply(reply)
        case .done(let reference, let todo):
            let threads = try ThreadService(profile: profile, paths: paths, omo: omo)
            try threads.store.completeSlackTodo(threadId: threads.requireThread(reference).id, todoId: todo)
        case .read(let channel, let thread, let limit):
            return try await .success(service().read(channel: channel, thread: thread, limit: limit))
        case .listen:
            let current = try account()
            guard current.canListen else {
                throw UsageError(message: "Enable Slack and store both the bot and app tokens.")
            }
            await SlackBridge(account: current, api: api).listen { status in
                let line = switch status {
                case .connecting: "Connecting to Slack"
                case .connected: "Connected to Slack"
                case .error(let message): message
                }
                FileHandle.standardError.write(Data((line + "\n").utf8))
            }
        }
        return .success()
    }
}
