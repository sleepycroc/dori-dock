import Foundation

func modeJSON(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

struct PendingMode: Codable, Hashable, Sendable {
    let id: String
    let thread: String
    let createdAt: Date
    let mode: SlackMode
    let original: SlackMode?
    let activation: Bool

    var valid: Bool {
        guard UUID(uuidString: id) != nil, !SlackContent.containsToken(thread) else { return false }
        do {
            try mode.validate()
            try original?.validate()
            return true
        } catch { return false }
    }

    func authorize(in conversation: OwnerConversation) throws {
        guard conversation.id == thread, try conversation.store.hasOwnerMessage(in: thread, after: createdAt) else {
            throw UsageError(message: "Wait for a newer owner message confirming this change in the original dock thread.")
        }
    }
}

struct OwnerConversation {
    let id: String
    let store: ThreadStore

    init(_ reference: String?, in threads: ThreadService) throws {
        let denied = UsageError(message: "Changes require --thread of an existing non-Slack owner conversation.")
        guard let reference else { throw denied }
        do { id = try threads.requireThread(reference).id }
        catch ThreadServiceError.invalidThread, ThreadStoreError.missingThread { throw denied }
        store = threads.store
        guard try store.slackThread(threadId: id) == nil, !SlackContent.containsToken(id) else { throw denied }
    }
}

enum SlackModeCommand {
    case list, templates, show(String), export(String, String)
    case draft([String: String]), confirm(String), enable(String), disable(String), remove(String), load(String)

    init(_ words: [String], flags: [String: String]) throws {
        let invalid = UsageError(message: "Invalid Slack mode options. See dori-dock --help.")
        switch (words.first, words.count, flags.count) {
        case ("list", 1, 0): self = .list
        case ("templates", 1, 0): self = .templates
        case ("show", 2, 0): self = .show(words[1])
        case ("enable", 2, 0): self = .enable(words[1])
        case ("disable", 2, 0): self = .disable(words[1])
        case ("remove", 2, 0): self = .remove(words[1])
        case ("export", 2, 1):
            guard let out = flags["--out"] else { throw invalid }
            self = .export(words[1], out)
        case ("import", 1, 1):
            guard let file = flags["--file"] else { throw invalid }
            self = .load(file)
        case ("confirm", 1, 1):
            guard let draft = flags["--draft"] else { throw invalid }
            self = .confirm(draft)
        case ("draft", 1, _):
            guard !flags.isEmpty, flags.keys.allSatisfy({
                ["--mode-id", "--from-template", "--name", "--situation", "--when", "--does", "--channels",
                 "--channel-reply", "--reply", "--lookup", "--handoff", "--draft-needs-ok", "--stay-out",
                 "--answer-once"].contains($0)
            }) else { throw invalid }
            self = .draft(flags)
        default: throw invalid
        }
    }

    func run(account: SlackAccount, api: SlackAPI, thread: String?) async throws -> String {
        var settings = account.settings
        func find(_ id: String) throws -> SlackMode {
            guard let mode = settings.modes.first(where: { $0.id == id }) else {
                throw UsageError(message: "Unknown Slack mode.")
            }
            return mode
        }
        func owner() throws -> OwnerConversation {
            try OwnerConversation(thread, in: ThreadService(profile: account.profile, paths: account.paths))
        }
        func activation(_ mode: SlackMode, in conversation: OwnerConversation) {
            settings.pendingModes.removeAll { $0.activation && $0.mode.id == mode.id }
            settings.pendingModes.append(.init(id: UUID().uuidString, thread: conversation.id, createdAt: Date(),
                                               mode: mode, original: nil, activation: true))
        }
        let output: String
        switch self {
        case .list: return try modeJSON(settings.modes)
        case .templates: return try modeJSON(SlackMode.templates)
        case .show(let id): return try modeJSON(find(id))
        case .export(let id, let path):
            try find(id).exported().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
            return ""
        case .load(let path):
            let conversation = try owner()
            let mode = try SlackMode.imported(from: Data(contentsOf: URL(fileURLWithPath: path)))
            settings.modes.append(mode)
            activation(mode, in: conversation)
            output = try modeJSON(mode)
        case .draft(let flags):
            let conversation = try owner()
            let original = try flags["--mode-id"].map(find)
            let mode = try await account.draftMode(flags, original: original, api: api)
            try mode.validate()
            let draft = PendingMode(id: UUID().uuidString.lowercased(), thread: conversation.id, createdAt: Date(),
                                    mode: mode, original: original, activation: false)
            settings.pendingModes.removeAll { !$0.activation && $0.thread == conversation.id }
            settings.pendingModes.append(draft)
            output = try modeJSON(draft)
        case .confirm(let id):
            let conversation = try owner()
            guard let draft = settings.pendingModes.first(where: { !$0.activation && $0.id == id }),
                  settings.modes.first(where: { $0.id == draft.mode.id }) == draft.original else {
                throw UsageError(message: "Missing or stale draft. Draft the change again.")
            }
            try draft.authorize(in: conversation)
            settings.pendingModes.removeAll { $0.id == id }
            if let index = settings.modes.firstIndex(where: { $0.id == draft.mode.id }) {
                settings.modes[index] = draft.mode
            } else { settings.modes.append(draft.mode) }
            if draft.mode.imported && !draft.mode.enabled { activation(draft.mode, in: conversation) }
            output = try modeJSON(draft.mode)
        case .enable(let id), .disable(let id):
            let conversation = try owner()
            var mode = try find(id)
            if case .enable = self {
                if mode.imported && !mode.enabled {
                    guard let pending = settings.pendingModes.first(where: { $0.activation && $0.mode == mode }) else {
                        throw UsageError(message: "Review and confirm this imported mode in Settings first.")
                    }
                    try pending.authorize(in: conversation)
                    settings.pendingModes.removeAll { $0.id == pending.id }
                }
                mode.enabled = true
            } else if mode.enabled {
                mode.enabled = false
                if mode.imported { activation(mode, in: conversation) }
            }
            settings.modes = settings.modes.map { $0.id == id ? mode : $0 }
            output = try modeJSON(mode)
        case .remove(let id):
            _ = try owner()
            guard try !find(id).builtIn else { throw UsageError(message: "Disable the built-in mode instead.") }
            settings.modes.removeAll { $0.id == id }
            settings.pendingModes.removeAll { $0.mode.id == id }
            output = ""
        }
        try account.saveBehavior(settings)
        return output
    }
}

private extension SlackAccount {
    func draftMode(_ options: [String: String], original: SlackMode?, api: SlackAPI) async throws -> SlackMode {
        var flags = options
        flags.removeValue(forKey: "--mode-id")
        var mode = original ?? SlackMode()
        if let template = flags.removeValue(forKey: "--from-template") {
            guard var copy = SlackMode.templates.first(where: { $0.id == template }) else {
                throw UsageError(message: "Unknown mode template.")
            }
            copy.id = mode.id
            copy.enabled = mode.enabled
            copy.builtIn = mode.builtIn
            copy.imported = mode.imported
            mode = copy
        } else if original == nil && !["--name", "--situation", "--when", "--does"].allSatisfy({ flags[$0] != nil }) {
            throw UsageError(message: "Provide --from-template or --name, --situation, --when and --does.")
        }
        if let raw = flags.removeValue(forKey: "--situation") {
            guard let situation = SlackMode.Situation(rawValue: raw) else { throw UsageError(message: "Unknown situation.") }
            mode.situation = situation
        }
        mode.name = flags.removeValue(forKey: "--name") ?? mode.name
        mode.when = flags.removeValue(forKey: "--when") ?? mode.when
        mode.does = flags.removeValue(forKey: "--does") ?? mode.does
        return try await applyOptions(flags, to: mode, api: api)
    }
}
