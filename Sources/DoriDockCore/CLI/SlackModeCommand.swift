import Foundation

func modeJSON(_ value: some Encodable) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return String(decoding: try encoder.encode(value), as: UTF8.self)
}

struct PendingMode: Codable, Hashable, Sendable {
    enum Action: String, Codable, Sendable { case enable, disable, remove, mention }

    let id: String
    let thread: String
    let createdAt: Date
    let mode: SlackMode
    let original: SlackMode?
    let activation: Bool
    // Ordinary document drafts, including those saved before toggle drafts, have no action.
    var action: Action?
    var originalMention: SlackOwnerMention?
    var proposedMention: SlackOwnerMention?

    var valid: Bool {
        guard UUID(uuidString: id) != nil, !SlackContent.containsToken(thread) else { return false }
        do {
            try mode.validate()
            try original?.validate()
            try proposedMention?.validate()
            guard originalMention?.ownerUserId == proposedMention?.ownerUserId else { return false }
            return true
        } catch { return false }
    }

    func authorize(in conversation: OwnerConversation) throws {
        guard conversation.id == thread, try conversation.store.hasOwnerMessage(in: thread, after: createdAt) else {
            throw UsageError(message: "Wait for a newer owner message confirming this change in the original dock thread.")
        }
    }

    func stage(in snapshot: SlackSettings, account: SlackAccount) throws -> CLIResult {
        try mode.validate()
        let json = try modeJSON(self)
        var updated = snapshot
        updated.pendingModes.removeAll { !$0.activation && $0.thread == thread }
        updated.pendingModes.append(self)
        try account.saveBehavior(updated)
        guard action != nil else { return .success(json) }
        return CLIResult(exitCode: 64, stdout: json,
                         stderr: "dori-dock: Change pending. After owner approval, use slack mode confirm with --draft \(id).")
    }
}

struct OwnerConversation {
    let id: String
    let store: ThreadStore
    let fromSlack: Bool

    init(_ reference: String?, in threads: ThreadService, settings: SlackSettings?) throws {
        let denied = UsageError(message: "Use --thread of a non-Slack owner conversation or an enabled owner command.")
        guard let reference else { throw denied }
        do { id = try threads.requireThread(reference).id }
        catch ThreadServiceError.invalidThread, ThreadStoreError.missingThread { throw denied }
        store = threads.store
        guard !SlackContent.containsToken(id) else { throw denied }
        if let link = try store.slackThread(threadId: id) {
            guard let settings, settings.capabilities.settingsFromSlack, try store.ownerInput(link, settings: settings) else { throw denied }
            fromSlack = true
        } else { fromSlack = false }
    }
}

enum SlackModeCommand {
    case list, templates, show(String), export(String, String)
    case draft([String: String]), confirm(String), change(PendingMode.Action, String), load(String)

    init(_ words: [String], flags: [String: String]) throws {
        let invalid = UsageError(message: "Invalid Slack mode options. See dori-dock --help.")
        switch (words.first, words.count, flags.count) {
        case ("list", 1, 0): self = .list
        case ("templates", 1, 0): self = .templates
        case ("show", 2, 0): self = .show(words[1])
        case (let name?, 2, 0):
            guard let action = PendingMode.Action(rawValue: name), action != .mention else { throw invalid }
            self = .change(action, words[1])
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

    func run(account: SlackAccount, api: SlackAPI, thread: String?) async throws -> CLIResult {
        var settings = account.settings
        func find(_ id: String) throws -> SlackMode {
            guard let mode = settings.modes.first(where: { $0.id == id }) else {
                throw UsageError(message: "Unknown Slack mode.")
            }
            return mode
        }
        func owner() throws -> OwnerConversation {
            try OwnerConversation(thread, in: ThreadService(profile: account.profile, paths: account.paths), settings: settings)
        }
        func requireActivation(_ mode: SlackMode, in conversation: OwnerConversation) {
            guard !settings.pendingModes.contains(where: { $0.activation && $0.mode.id == mode.id }) else { return }
            settings.pendingModes.append(.init(id: UUID().uuidString, thread: conversation.id, createdAt: Date(),
                                               mode: mode, original: nil, activation: true))
        }
        let output: String
        switch self {
        case .list: return try .success(modeJSON(settings.modes))
        case .templates: return try .success(modeJSON(SlackMode.templates))
        case .show(let id): return try .success(modeJSON(find(id)))
        case .export(let id, let path):
            try find(id).exported().write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
            return .success()
        case .load(let path):
            let conversation = try owner()
            let mode = try SlackMode.imported(from: Data(contentsOf: URL(fileURLWithPath: path)))
            if conversation.fromSlack {
                let draft = PendingMode(id: UUID().uuidString, thread: conversation.id, createdAt: Date(),
                                        mode: mode, original: nil, activation: false)
                return try draft.stage(in: settings, account: account)
            }
            settings.modes.append(mode)
            requireActivation(mode, in: conversation)
            output = try modeJSON(mode)
        case .draft(let flags):
            let conversation = try owner()
            let original = try flags["--mode-id"].map(find)
            let mode = try await account.draftMode(flags, original: original, api: api)
            let draft = PendingMode(id: UUID().uuidString.lowercased(), thread: conversation.id, createdAt: Date(),
                                    mode: mode, original: original, activation: false)
            return try draft.stage(in: settings, account: account)
        case .change(let action, let id):
            let conversation = try owner()
            let original = try find(id)
            var proposed = original
            switch action {
            case .mention: throw UsageError(message: "Use slack mention to propose built-in behavior.")
            case .enable: proposed.enabled = true
            case .disable: proposed.enabled = false
            case .remove:
                guard !original.builtIn else { throw UsageError(message: "Disable the built-in mode instead.") }
            }
            let draft = PendingMode(id: UUID().uuidString.lowercased(), thread: conversation.id, createdAt: Date(),
                                    mode: proposed, original: original, activation: false, action: action)
            return try draft.stage(in: settings, account: account)
        case .confirm(let id):
            let conversation = try owner()
            guard let draft = settings.pendingModes.first(where: { !$0.activation && $0.id == id }),
                  settings.modes.first(where: { $0.id == draft.mode.id }) == draft.original else {
                throw UsageError(message: "Missing or stale draft. Draft the change again.")
            }
            try draft.authorize(in: conversation)
            if let mention = draft.proposedMention {
                guard settings.ownerMention == draft.originalMention else { throw UsageError(message: "Stale mention draft.") }
                settings.ownerMention = mention
            }
            settings.pendingModes.removeAll { $0.id == id }
            let mode = draft.mode
            switch draft.action {
            case .remove:
                guard !mode.builtIn else { throw UsageError(message: "Disable the built-in mode instead.") }
                settings.modes.removeAll { $0.id == mode.id }
                settings.pendingModes.removeAll { $0.mode.id == mode.id }
                output = ""
            case .enable, .disable, .mention, nil:
                if mode.imported, mode.enabled, draft.original?.enabled == false {
                    // The proposal checks the current document; the import binds its stable ID to the original thread.
                    guard let pending = settings.pendingModes.first(where: { $0.activation && $0.mode.id == mode.id }) else {
                        throw UsageError(message: "Review and confirm this imported mode in Settings first.")
                    }
                    try pending.authorize(in: conversation)
                    settings.pendingModes.removeAll { $0.id == pending.id }
                }
                if let index = settings.modes.firstIndex(where: { $0.id == mode.id }) {
                    settings.modes[index] = mode
                } else { settings.modes.append(mode) }
                if mode.imported, !mode.enabled, draft.original?.enabled != false {
                    requireActivation(mode, in: conversation)
                }
                output = try draft.action == .mention ? modeJSON(MentionOutput(settings: settings)) : modeJSON(mode)
            }
        }
        try account.saveBehavior(settings)
        return .success(output)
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
