import Foundation

struct BlockCommand {
    static let invalid = UsageError(message: "Invalid block command. See dori-dock --help.")
    let kind, verb, profileId: String
    let operation: String?
    let flags: [String: [String]]

    init(_ args: [String]) throws {
        guard args.count >= 2 else { throw Self.invalid }
        kind = args[0]
        verb = args[1]
        var values: [String: [String]] = [:]
        var word: String?
        var tokens = args.dropFirst(2).makeIterator()
        while let key = tokens.next() {
            if !key.hasPrefix("--") {
                guard word == nil else { throw Self.invalid }
                word = key
                continue
            }
            let repeated = kind == "view" ? ["--placement","--status","--source","--label"] : ["--sender","--origin"]
            guard values[key] == nil || repeated.contains(key) else { throw Self.invalid }
            if key == "--json" { values[key] = []; continue }
            guard let raw = tokens.next(), !raw.hasPrefix("--"), !raw.allSatisfy(\.isWhitespace),
                  key == "--does" || (!SlackContent.containsToken(raw) && !raw.contains(where: \.isNewline)) else {
                throw Self.invalid
            }
            values[key, default: []].append(key == "--does" ? SlackContent.redacted(raw) : raw)
        }
        guard let id = values.removeValue(forKey: "--dori")?.first, (verb == "draft") == (word != nil) else {
            throw Self.invalid
        }
        profileId = id
        operation = word
        flags = values
    }

    func only(_ keys: [String]) throws {
        guard flags.keys.allSatisfy(keys.contains) else { throw Self.invalid }
    }

    func value(_ key: String) -> String? { flags[key]?.first }
    func require(_ key: String) throws -> String {
        guard let raw = value(key) else { throw Self.invalid }
        return raw
    }

    func run(paths: DockPaths) throws -> CLIResult {
        let settings = SettingsStore(paths: paths, locations: .init())
        let config = try settings.load()
        try settings.validate(config)
        guard let profile = config.profiles.first(where: { $0.id == profileId }) else { throw Self.invalid }
        let blocks = profile.blocks ?? .init()
        if kind == "thread" {
            try only(["--set", "--thread"])
            let set = try require("--set")
            try settings.withLatest(id: profileId) { latest in
                let service = try ThreadService(profile: latest, paths: paths)
                let id = try service.requireThread(require("--thread")).id
                switch verb {
                case "status":
                    let statuses = latest.blocks?.statuses ?? []
                    guard set == "none" || statuses.contains(where: { $0.id == set }) else { throw Self.invalid }
                    try service.store.setCustomStatus(threadId: id, statusId: set == "none" ? nil : set)
                case "placement":
                    guard let placement = ThreadPlacement(rawValue: set) else { throw Self.invalid }
                    try service.store.setPlacement(threadId: id, placement)
                default: throw Self.invalid
                }
            }
            return .success()
        }
        if verb == "list" {
            try only(["--json"])
            let json = flags["--json"] != nil
            switch kind {
            case "rule":
                if json { return try .success(modeJSON(profile.rules)) }
                return .success(profile.rules.map { "\($0.id) \($0.enabled ? "on" : "off") \($0.summary)" }.joined(separator: "\n"))
            case "view":
                if json { return try .success(modeJSON(blocks.effectiveViews)) }
                return .success(blocks.effectiveViews.map { "\($0.id) \($0.name)" }.joined(separator: "\n"))
            default:
                if json { return try .success(modeJSON(blocks.statuses)) }
                return .success(blocks.statuses.map { "\($0.id) \($0.name)" }.joined(separator: "\n"))
            }
        }
        let ref = try require("--thread")
        var output = ""
        try settings.update(id: profileId) { saved in
            let service = try ThreadService(profile: saved, paths: paths)
            let owner = try OwnerConversation(ref, in: service, settings: saved.slack)
            var updated = saved
            var state = saved.blocks ?? .init()
            switch verb {
            case "draft":
                let (change, summary) = try proposal(saved, state)
                let draft = BlockDraft(id: UUID().uuidString.lowercased(), threadId: owner.id,
                                       summary: summary.split(whereSeparator: \.isNewline).joined(separator: " "),
                                       createdAt: Date(), change: change)
                state.pending.removeAll { $0.threadId == owner.id }
                state.pending.append(draft)
                output = "Draft \(draft.id): \(draft.summary)"
            case "confirm":
                try only(["--thread", "--draft"])
                let id = try require("--draft")
                guard let draft = state.pending.first(where: { $0.id == id && $0.threadId == owner.id }),
                      try owner.store.hasOwnerMessage(in: owner.id, after: draft.createdAt) else {
                    throw UsageError(message: "This draft needs the owner's ok in the original conversation.")
                }
                try apply(draft.change, to: &updated, state: &state)
                state.pending.removeAll { $0.id == id }
            default: throw Self.invalid
            }
            updated.blocks = state
            return updated
        }
        return .success(output)
    }

    private func apply(_ change: BlockDraft.Change, to profile: inout DoriProfile, state: inout DockBlocks) throws {
        let stale = UsageError(message: "Missing or stale draft. Draft the change again.")
        switch (kind, change) {
        case ("rule", .rule(let old, let new, let snapshot)):
            guard let id = old?.id ?? new?.id else { throw stale }
            let current = profile.rules.first { $0.id == id }
            if let key = DefaultRule(rawValue: id) {
                guard let old, let new, let current,
                      snapshot == DefaultRuleSnapshot(original: old, proposed: new, slack: profile.slack),
                      old.enabled == new.enabled || current.enabled == old.enabled,
                      old.actionName == new.actionName || current.actionName == old.actionName,
                      old.placement == new.placement || current.placement == old.placement else { throw stale }
                try profile.setDefaultRule(key, enabled: old.enabled == new.enabled ? nil : new.enabled,
                                           action: old.actionName == new.actionName ? nil : new.actionName,
                                           placement: old.placement == new.placement ? nil : new.placement)
                state.defaults = profile.blocks?.defaults ?? [:]
                return
            }
            guard current == old else { throw stale }
            let new = new?.normalizedOriginsRule
            if let i = state.rules.firstIndex(where: { $0.id == id }) {
                if let new { state.rules[i] = new } else { state.rules.remove(at: i) }
            } else if var new {
                new.createdAt = Date()
                state.rules.append(new)
            }
        case ("view", .views(let old, let new)):
            guard state.effectiveViews == old else { throw stale }
            state.views = new
        case ("status", .status(let old, let new)):
            guard let id = old?.id ?? new?.id, state.statuses.first(where: { $0.id == id }) == old else { throw stale }
            if let i = state.statuses.firstIndex(where: { $0.id == id }) {
                if let new { state.statuses[i] = new } else { state.statuses.remove(at: i) }
            } else if let new { state.statuses.append(new) }
        default: throw stale
        }
    }
}
