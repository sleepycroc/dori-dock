import Foundation

extension ThreadStore {
    func ownerInput(_ link: SlackThread, settings: SlackSettings) throws -> Bool {
        guard link.origin == .owner, let member = settings.ownerMention.ownerUserId,
              member == link.requesterId, settings.teamId == link.teamId else { return false }
        return try readRows("""
            SELECT role,source,slack_user_id,slack_via FROM messages
            WHERE thread_id=? AND role IN ('owner','requester') ORDER BY rowid DESC LIMIT 1
            """, [.text(link.threadId)]) { row in
            row.text(0) == "owner" && (row.text(1) != "slack" || (row.text(2) == member && row.text(3) == "ownerCommand"))
        }.first == true
    }
}

struct PendingSettings: Codable, Hashable, Sendable {
    let id, thread: String
    let createdAt: Date
    let changes, originals: [String: String]

    var valid: Bool {
        guard UUID(uuidString: id) != nil, !SlackContent.containsToken(thread), !changes.isEmpty,
              changes.keys == originals.keys else { return false }
        var sample = SlackSettings(appName: "", ownerName: "")
        return (try? sample.apply(changes)) != nil
    }
}

private extension SlackSettings {
    // Capture only touched fields. Confirming against a newer snapshot preserves unrelated edits.
    mutating func apply(_ changes: [String: String]) throws -> [String: String] {
        let invalid = UsageError(message: "Invalid Slack setting or value. See dori-dock --help.")
        let switches: [String: WritableKeyPath<Self, Bool>] = [
            "owner-dm": \.capabilities.ownerCommands.directMessage,
            "owner-app-mention": \.capabilities.ownerCommands.appMention,
            "owner-untagged": \.capabilities.ownerCommands.untaggedChannel,
            "post-first": \.capabilities.postFirst, "edit-own": \.capabilities.editOwnMessages,
            "receipt": \.capabilities.receipt, "settings-from-slack": \.capabilities.settingsFromSlack,
            "send-as-owner": \.sendAsOwner,
        ]
        var originals: [String: String] = [:]
        for (key, value) in changes {
            if let path = switches[key] {
                guard ["on", "off"].contains(value) else { throw invalid }
                originals[key] = self[keyPath: path] ? "on" : "off"
                self[keyPath: path] = value == "on"
                continue
            }
            switch key {
            case "who":
                originals[key] = try modeJSON(whoCanAsk)
                switch value {
                case "everyone": whoCanAsk = .everyone
                case "members": whoCanAsk = .members
                case "members-and-guests": whoCanAsk = .membersAndGuests
                default: throw invalid
                }
            case "read":
                originals[key] = readScope.rawValue
                switch value {
                case "public": readScope = .publicChannels
                case "invited": readScope = .invitedChannelsOnly
                case "invited-and-dm": readScope = .invitedChannelsAndDirectMessages
                default: throw invalid
                }
            case "requests-default":
                guard let action = SlackRequestPolicy.Action(rawValue: value) else { throw invalid }
                originals[key] = capabilities.requests.defaultAction.rawValue
                capabilities.requests.defaultAction = action
            default:
                let parts = key.split(separator: ":", maxSplits: 1)
                let action = SlackRequestPolicy.Action(rawValue: value)
                guard parts.count == 2, action != nil || value == "default" else { throw invalid }
                let id = String(parts[1])
                let path: WritableKeyPath<SlackRequestPolicy, [String: SlackRequestPolicy.Action]>
                switch parts[0] {
                case "request-person" where SlackRequestPolicy.isRequesterID(id): path = \.people
                case "request-channel" where SlackRequestPolicy.isConversationID(id): path = \.channels
                case "request-type" where SlackWorkType(rawValue: id) != nil: path = \.workTypes
                default: throw invalid
                }
                originals[key] = capabilities.requests[keyPath: path][id]?.rawValue ?? "default"
                capabilities.requests[keyPath: path][id] = action
            }
        }
        return originals
    }
}

enum SlackSettingsCommand {
    case show, set(String, String), confirm(String, String)

    private struct Output: Encodable {
        let capabilities: SlackCapabilities
        let whoCanAsk: SlackAudience
        let readScope: SlackReadScope
        let sendAsOwner: Bool
    }

    func run(account: SlackAccount, api: SlackAPI) async throws -> CLIResult {
        var settings = account.settings
        func owner(_ thread: String) throws -> OwnerConversation {
            try OwnerConversation(thread, in: ThreadService(profile: account.profile, paths: account.paths), settings: settings)
        }
        switch self {
        case .show: break
        case .set(let thread, let raw):
            let conversation = try owner(thread)
            var changes: [String: String] = [:]
            let channels = raw.contains("request-channel:#") ? try await account.invitedChannels(api: api) : []
            for item in raw.split(separator: ",", omittingEmptySubsequences: false) {
                let pair = item.split(separator: "=", omittingEmptySubsequences: false)
                guard pair.count == 2 else { throw UsageError(message: "Expected key=value.") }
                var key = String(pair[0])
                if key.hasPrefix("request-channel:#"),
                   let channel = channels.first(where: { "request-channel:#" + $0.name == key }) {
                    key = "request-channel:" + channel.id
                }
                guard changes[key] == nil else { throw UsageError(message: "Duplicate Slack setting.") }
                changes[key] = String(pair[1])
            }
            let originals = try settings.apply(changes)
            if conversation.fromSlack {
                let draft = PendingSettings(id: UUID().uuidString, thread: conversation.id, createdAt: Date(),
                                            changes: changes, originals: originals)
                settings = account.settings
                settings.pendingSettings.removeAll { $0.thread == conversation.id }
                settings.pendingSettings.append(draft)
                try account.saveBehavior(settings)
                return try CLIResult(exitCode: 64, stdout: modeJSON(draft),
                                     stderr: "After owner approval use slack settings confirm --draft \(draft.id).")
            }
            try account.saveBehavior(settings)
        case .confirm(let thread, let id):
            let conversation = try owner(thread)
            guard conversation.fromSlack,
                  let draft = settings.pendingSettings.first(where: { $0.id == id && $0.thread == conversation.id }),
                  try conversation.store.hasOwnerMessage(in: conversation.id, after: draft.createdAt),
                  try settings.apply(draft.changes) == draft.originals else {
                throw UsageError(message: "Expected a current draft and a newer owner confirmation in the same thread.")
            }
            settings.pendingSettings.removeAll { $0.id == id }
            try account.saveBehavior(settings)
        }
        return try .success(modeJSON(Output(capabilities: settings.capabilities, whoCanAsk: settings.whoCanAsk,
                                            readScope: settings.readScope, sendAsOwner: settings.sendAsOwner)))
    }
}
