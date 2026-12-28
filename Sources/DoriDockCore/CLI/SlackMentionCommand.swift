import Foundation

extension SlackOwnerMention {
    func output() throws -> String {
        var safe = self
        safe.ownerUserName = ownerUserName.map(SlackContent.redacted)
        safe.rules = SlackContent.redacted(rules)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return String(decoding: try encoder.encode(safe), as: UTF8.self)
    }
}

extension SlackAccount {
    func editMentions(_ flags: [String: String], api: SlackAPI) async throws -> String {
        var value = settings.ownerMention
        let invalid = UsageError(message: "Invalid Slack mention option. See dori-dock --help.")
        func toggle(_ input: String) throws -> Bool {
            switch input {
            case "on": true
            case "off": false
            default: throw invalid
            }
        }
        func mode(_ input: String) throws -> SlackOwnerReplyMode {
            switch input {
            case "answer": .answerAndNotify
            case "notify": .notifyOnly
            default: throw invalid
            }
        }
        func list(_ input: String) -> [String] {
            input.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let lookup = ["--channels", "--channel-reply"].contains { flags[$0]?.contains("#") == true }
        let channels = lookup ? try await invitedChannels(api: api) : []
        func channelID(_ key: String) throws -> String {
            if key.wholeMatch(of: /[CG][A-Z0-9]+/) != nil { return key }
            guard let channel = channels.first(where: { "#" + $0.name == key }) else {
                throw UsageError(message: "Expected an invited #channel or a C/G channel ID.")
            }
            return channel.id
        }
        for (flag, input) in flags {
            switch flag {
            case "--enabled": value.enabled = try toggle(input)
            case "--channels":
                value.channels = input == "all" ? .allInvited : .selected(try list(input).map(channelID))
            case "--channel-reply":
                for entry in list(input) {
                    let parts = entry.split(separator: "=", omittingEmptySubsequences: false)
                    guard parts.count == 2 else { throw invalid }
                    let id = try channelID(String(parts[0]))
                    value.channelReplyModes[id] = parts[1] == "default" ? nil : try mode(String(parts[1]))
                }
            case "--groups":
                value.groups = try await resolveGroups(list(input), api: api)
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
                guard flags["--clear-rules"] == nil, !SlackContent.containsToken(input) else { throw invalid }
                value.rules = input
            case "--clear-rules": value.rules = ""
            default: throw invalid
            }
        }
        do { try value.validate() }
        catch let error as SettingsValidationError { throw UsageError(message: error.description) }
        try saveMentions(value)
        return try value.output()
    }

    private func resolveGroups(_ entries: [String], api: SlackAPI) async throws -> SlackGroupMentions {
        var result = SlackGroupMentions()
        if entries == ["none"] { return result }
        var groups: [SlackUserGroup] = []
        if entries.contains(where: { $0.hasPrefix("@") }) {
            guard let owner = settings.ownerMention.ownerUserId else {
                throw UsageError(message: "Link your Slack account in Settings before choosing group handles.")
            }
            groups = try await userGroups(for: owner, api: api)
        }
        for entry in entries {
            switch entry {
            case "here": result.here = true
            case "channel": result.channel = true
            default:
                if entry.hasPrefix("@") {
                    guard let group = groups.first(where: { "@" + $0.handle == entry }) else {
                        throw UsageError(message: "Choose a Slack user group that includes the linked owner.")
                    }
                    result.userGroups.append(group.id)
                } else {
                    result.userGroups.append(entry)
                }
            }
        }
        return result
    }
}
