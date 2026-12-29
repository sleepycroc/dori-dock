import Foundation

struct MentionOutput: Encodable {
    let settings: SlackSettings

    func encode(to encoder: Encoder) throws {
        var scope = settings.ownerMention
        scope.ownerUserName = scope.ownerUserName.map(SlackContent.redacted)
        try scope.encode(to: encoder)
        try LegacyMentionBehavior(settings.ownerMode).encode(to: encoder)
    }
}

extension SlackAccount {
    func editMentions(_ flags: [String: String], in owner: OwnerConversation, api: SlackAPI) async throws -> CLIResult {
        var updated = settings
        var proposed = try await applyOptions(flags, to: settings.ownerMode, api: api)
        if let enabled = flags["--enabled"] { updated.ownerMention.enabled = try toggle(enabled) }
        if let groups = flags["--groups"] {
            updated.ownerMention.groups = try await resolveGroups(list(groups), api: api)
        }
        if let channels = flags["--channels"] {
            updated.ownerMention.channels = channels == "all" ? .allInvited : .selected(proposed.channels)
            proposed.channels = settings.ownerMode.channels
        }
        do {
            try updated.ownerMention.validate()
            if owner.fromSlack {
                let draft = PendingMode(id: UUID().uuidString.lowercased(), thread: owner.id, createdAt: Date(),
                                        mode: proposed, original: settings.ownerMode, activation: false, action: .mention,
                                        originalMention: settings.ownerMention, proposedMention: updated.ownerMention)
                return try draft.stage(in: settings, account: self)
            }
            if flags.keys.contains(where: { !["--enabled", "--groups", "--channels"].contains($0) }) {
                let draft = PendingMode(id: UUID().uuidString.lowercased(), thread: owner.id, createdAt: Date(),
                                        mode: proposed, original: settings.ownerMode, activation: false, action: .mention)
                return try draft.stage(in: updated, account: self)
            }
        } catch let error as SettingsValidationError { throw UsageError(message: error.description) }
        try saveBehavior(updated)
        return try .success(modeJSON(MentionOutput(settings: updated)))
    }

    private func toggle(_ input: String) throws -> Bool {
        switch input {
        case "on": true
        case "off": false
        default: throw UsageError(message: "Expected on or off.")
        }
    }

    private func list(_ input: String) -> [String] {
        input.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    func applyOptions(_ flags: [String: String], to original: SlackMode, api: SlackAPI) async throws -> SlackMode {
        var value = original
        let invalid = UsageError(message: "Invalid Slack mention option. See dori-dock --help.")
        func mode(_ input: String) throws -> SlackOwnerReplyMode {
            switch input {
            case "answer": .answerAndNotify
            case "notify": .notifyOnly
            default: throw invalid
            }
        }
        let lookup = ["--channels", "--channel-reply"].contains { flags[$0]?.contains("#") == true }
        let channels = lookup ? try await invitedChannels(api: api) : []
        func channelID(_ key: String) throws -> String {
            if SlackSettings.isChannelID(key) { return key }
            guard let channel = channels.first(where: { "#" + $0.name == key }) else {
                throw UsageError(message: "Expected an invited #channel or a C/G channel ID.")
            }
            return channel.id
        }
        for (flag, input) in flags {
            switch flag {
            case "--enabled", "--groups": continue
            case "--channels":
                value.channels = input == "all" ? [] : try list(input).map(channelID)
            case "--channel-reply":
                var overrides = value.channelReplyModes ?? [:]
                for entry in list(input) {
                    let parts = entry.split(separator: "=", omittingEmptySubsequences: false)
                    guard parts.count == 2 else { throw invalid }
                    let id = try channelID(String(parts[0]))
                    overrides[id] = parts[1] == "default" ? nil : try mode(String(parts[1]))
                }
                value.channelReplyModes = overrides
            case "--reply": value.replyMode = try mode(input)
            case "--lookup":
                switch input {
                case "known": value.lookup = .knownContext
                case "search": value.lookup = .lookUp
                default: throw invalid
                }
            case "--handoff":
                switch input {
                case "pass": value.handoff = .passAsIs
                case "analyze": value.handoff = .firstAnalysis
                case "draft": value.handoff = .firstDraft
                default: throw invalid
                }
            case "--draft-needs-ok": value.draftNeedsOwnerOK = try toggle(input)
            case "--stay-out": value.stayOutWhenOwnerReplied = try toggle(input)
            case "--answer-once": value.answerOnceWhenBothMentioned = try toggle(input)
            case "--rules":
                guard flags["--clear-rules"] == nil else { throw invalid }
                value.does = input
            case "--clear-rules": value.does = ""
            default: throw invalid
            }
        }
        return value
    }

    private func resolveGroups(_ entries: [String], api: SlackAPI) async throws -> SlackGroupMentions {
        var result = SlackGroupMentions()
        if entries == ["none"] { return result }
        var groups: [SlackUserGroup] = []
        if entries.contains(where: { $0.hasPrefix("@") || $0.hasPrefix("S") }) {
            guard let owner = settings.ownerMention.ownerUserId else {
                throw UsageError(message: "Link your Slack account in Settings before choosing user groups.")
            }
            groups = try await userGroups(for: owner, api: api)
        }
        for entry in entries {
            switch entry {
            case "here": result.here = true
            case "channel": result.channel = true
            default:
                guard let group = groups.first(where: { $0.id == entry || "@" + $0.handle == entry }) else {
                    throw UsageError(message: "Choose a Slack user group that includes the linked owner.")
                }
                result.userGroups.append(group.id)
            }
        }
        return result
    }
}
