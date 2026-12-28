import Foundation

struct SlackCommand {
    private enum Action {
        case reply(SlackService.Reply)
        case done(thread: String, todo: String)
        case read(channel: String, thread: String?, limit: Int)
        case token(SlackCredentialStore.Kind, remove: Bool)
        case policy(String?)
        case mention(String?, [String: String])
        case manifest, status, listen
    }

    private let id: String
    private let action: Action

    init(_ arguments: ArraySlice<String>) throws {
        let usage = UsageError(message: "Invalid Slack arguments. See dori-dock --help.")
        guard let name = arguments.first else { throw usage }
        var options: [String: String] = [:]
        var iterator = arguments.dropFirst().makeIterator()
        while let key = iterator.next() {
            guard options[key] == nil else { throw usage }
            switch key {
            case "--remove", "--as-owner", "--clear-rules": options[key] = ""
            case "--dori", "--kind", "--thread", "--channel", "--limit", "--text", "--todo",
                 "--enabled", "--channels", "--channel-reply", "--groups", "--reply", "--lookup",
                 "--handoff", "--draft-needs-ok", "--stay-out", "--answer-once", "--rules":
                guard let value = iterator.next(), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !value.hasPrefix("--") || ["--text", "--todo", "--rules"].contains(key) else { throw usage }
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
        case "reply":
            action = try .reply(.init(thread: require("--thread"), text: require("--text"),
                                      todo: take("--todo"), asOwner: take("--as-owner") != nil))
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
        case "mention":
            let thread = take("--thread")
            action = .mention(thread, options)
            return
        case "listen": action = .listen
        default: throw usage
        }
        guard options.isEmpty else { throw usage }
    }

    func run(paths: DockPaths, api: SlackAPI, omo: OmoClient) async throws -> String {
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
        case .token(let kind, let remove):
            let credentials = SlackCredentialStore(paths: paths, profileId: id)
            if remove { try credentials.remove(kind: kind) }
            else {
                guard let token = readLine() else { throw UsageError(message: "Expected a token on stdin.") }
                try credentials.save(kind: kind, token: token)
            }
        case .manifest: return try settings.manifest()
        case .mention(let thread, let flags):
            if flags.isEmpty { return try settings.ownerMention.output() }
            let denied = UsageError(message: "Changes require --thread of an existing non-Slack owner conversation.")
            guard let thread else { throw denied }
            let threads = try ThreadService(profile: profile, paths: paths, omo: omo)
            let target: DockThread
            do { target = try threads.requireThread(thread) }
            catch ThreadServiceError.invalidThread, ThreadStoreError.missingThread { throw denied }
            guard try threads.store.slackThread(threadId: target.id) == nil else { throw denied }
            return try await account().editMentions(flags, api: api)
        case .policy(let thread):
            guard let thread else { return settings.policy }
            return try settings.policy(thread: thread, in: ThreadService(profile: profile, paths: paths, omo: omo))
        case .status: return try await account().status(api: api)
        case .reply(let reply): try await service().reply(reply)
        case .done(let reference, let todo):
            let threads = try ThreadService(profile: profile, paths: paths, omo: omo)
            try threads.store.completeSlackTodo(threadId: threads.requireThread(reference).id, todoId: todo)
        case .read(let channel, let thread, let limit):
            return try await service().read(channel: channel, thread: thread, limit: limit)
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
        return ""
    }
}
