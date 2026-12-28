import Foundation

struct SlackRouting {
    let text: String
    let via: SlackVia
    let mention: SlackMention?

    init?(event: SlackEvent, channel: SlackChannel, settings: SlackSettings) {
        guard let raw = event.text, let bot = settings.botUserId,
              event.user != settings.ownerMention.ownerUserId else { return nil }
        if channel.direct {
            guard channel.id.hasPrefix("D"), event.type == "message",
                  settings.readScope == .invitedChannelsAndDirectMessages else { return nil }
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
        mention = channel.direct ? nil : settings.ownerMention.reason(tags: tags, channel: channel.id)
        guard app || mention != nil else { return nil }
        via = app ? (mention == nil ? .app : .both) : .owner
        text = SlackContent.containsToken(raw) ? SlackContent.redacted(raw) :
            SlackContent.redacted(body.trimmingCharacters(in: .whitespacesAndNewlines))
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
