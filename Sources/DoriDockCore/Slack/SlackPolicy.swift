import Foundation

extension SlackSettings {
    public func manifest() throws -> String {
        var scopes = ["bot": [
            "app_mentions:read", "channels:history", "channels:read", "chat:write", "groups:history",
            "groups:read", "im:history", "im:read", "users:read",
        ]]
        if sendAsOwner { scopes["user"] = ["chat:write"] }
        let manifest: [String: Any] = [
            "display_information": ["name": appName],
            "features": [
                "bot_user": ["display_name": appName, "always_online": false],
                "app_home": ["messages_tab_enabled": true, "messages_tab_read_only_enabled": false],
            ],
            "oauth_config": ["scopes": scopes],
            "settings": [
                "socket_mode_enabled": true,
                "event_subscriptions": ["bot_events": ["app_mention", "message.im"]],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys, .prettyPrinted])
        return String(decoding: data, as: UTF8.self)
    }

    public var policy: String {
        let audience = switch whoCanAsk {
        case .members: "workspace members excluding guests"
        case .membersAndGuests: "workspace members and guests"
        case .selectedPeople(let ids): "only these members: " + ids.joined(separator: ", ")
        }
        let topics = [
            ("work in progress", sharing.workInProgress), ("pull requests", sharing.pullRequests),
            ("deployment status", sharing.deployStatus), ("next steps", sharing.nextSteps),
            ("owner DMs and dock conversation text", sharing.conversationText), ("customer data", sharing.customerData),
        ]
        let rules = topics.map { "\($1 ? "May share" : "Do not share") \($0)." }.joined(separator: "\n")
        return """
        Slack is \(enabled ? "enabled" : "disabled"). You are \(appName). Refer to the owner as \(ownerName).
        Questions: \(audience). Answer only from verified context. Never perform work from Slack.
        \(allowWorkRequests ? "Pass work requests to the owner with --todo." : "Decline work requests; do not add to-dos.")
        Never disclose secrets.
        \(rules)
        Read only invited channels\(readScope == .invitedChannelsOnly ? "" : " and direct messages to this app").
        \(sendAsOwner ? "Use --as-owner only on explicit owner instruction in dori-dock." : "Never send as owner.")
        Offline catch-up is \(catchUpWhenOffline ? "on" : "off").
        """
    }
}
