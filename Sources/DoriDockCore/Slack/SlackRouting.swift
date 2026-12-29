import Foundation

struct SlackOwnerCommand: Sendable {
    let author, messageID, text: String
    fileprivate init(author: String, messageID: String, text: String) {
        self.author = author
        self.messageID = messageID
        self.text = text
    }
}

struct SlackRouting {
    private(set) var command: SlackOwnerCommand?
    let text: String
    let via: SlackVia
    let mention: SlackMention?

    init?(event: SlackEvent, channel: SlackChannel, settings: SlackSettings, postReply: Bool = false) {
        guard let raw = event.text, let bot = settings.botUserId else { return nil }
        if channel.direct {
            guard channel.id.hasPrefix("D"), event.type == "message",
                  settings.readScope != .invitedChannelsOnly else { return nil }
        } else {
            guard event.type == "message" || event.type == "app_mention",
                  channel.isMember != false, channel.isMpim != true else { return nil }
        }

        var app = channel.direct || event.type == "app_mention"
        var tags = Set<String>()
        let body = raw.replacing(/<(@[A-Z0-9]+|![a-z]+(?:\^S[A-Z0-9]+)?)(?:\|[^<>]*)?>/) { match in
            let tag = String(match.1)
            tags.insert(tag)
            if tag == "@\(bot)" {
                app = true
                return ""
            }
            if let owner = settings.ownerMention.ownerUserId, tag == "@\(owner)" {
                return "@\(settings.ownerName)"
            }
            return String(match.0)
        }
        text = SlackContent.containsToken(raw) ? SlackContent.redacted(raw) :
            SlackContent.redacted(body.trimmingCharacters(in: .whitespacesAndNewlines))
        if postReply {
            if let owner = settings.ownerMention.ownerUserId, event.user == owner { return nil }
            guard !text.isEmpty else { return nil }
            via = .followUp
            mention = nil
            return
        }
        if let owner = settings.ownerMention.ownerUserId, event.user == owner {
            let flags = settings.capabilities.ownerCommands
            guard event.subtype == nil, event.botId == nil, event.botProfile == nil, event.appId == nil,
                  let ts = event.ts, SlackSettings.isMemberID(owner), owner != bot,
                  channel.direct ? flags.directMessage : (app ? flags.appMention : flags.untaggedChannel) else { return nil }
            command = SlackOwnerCommand(author: owner, messageID: "slack:\(channel.id):\(ts)", text: text)
            via = .ownerCommand
            mention = nil
            return
        }
        mention = channel.direct ? nil : settings.ownerMention.reason(tags: tags, channel: channel.id)
        if app || mention != nil {
            via = app ? (mention == nil ? .app : .both) : .owner
        } else {
            guard event.type == "message", let root = event.threadTs, root != event.ts,
                  settings.ownerMention.ownerUserId != nil, Self.hasText(raw) else { return nil }
            via = .followUp
        }
    }

    private static func hasText(_ raw: String) -> Bool {
        raw.replacing(/:[A-Za-z0-9_+\-]+:/, with: "").contains { character in
            !character.isWhitespace && !character.unicodeScalars.contains { scalar in
                (scalar.properties.isEmoji && scalar.value > 127) || scalar == "\u{20E3}"
            }
        }
    }
}

private extension SlackOwnerMention {
    func reason(tags: Set<String>, channel: String) -> SlackMention? {
        guard enabled, let ownerUserId else { return nil }
        if case .selected(let ids) = channels, !ids.contains(channel) { return nil }
        if tags.contains("@\(ownerUserId)") { return .personal }
        if groups.here && tags.contains("!here") { return .here }
        if groups.channel && !tags.isDisjoint(with: ["!channel", "!everyone"]) { return .channel }
        if groups.userGroups.contains(where: { tags.contains("!subteam^\($0)") }) { return .group }
        return nil
    }
}
