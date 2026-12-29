import Foundation

extension SlackService {
    struct Publication {
        let thread, channel, text: String
        let asOwner: Bool
    }

    func namedChannel(_ target: String, includePublic: Bool) async throws -> SlackChannel {
        let name = String(target.dropFirst())
        let joined = try await api.channels(scope: .invitedChannelsOnly, token: token)
        if let found = joined.first(where: { $0.name == name && $0.isMember != false && !$0.direct && $0.isMpim != true }) {
            return found
        }
        if includePublic {
            let channels = try await api.channels(scope: .publicChannels, token: token, publicOnly: true)
            if let found = channels.first(where: { $0.name == name && $0.isPrivate == false && $0.id.hasPrefix("C") }) {
                return found
            }
        }
        throw UsageError(message: "Slack conversation outside the bot's allowed memberships.")
    }

    private func authorize(_ thread: String, settings: SlackSettings, asOwner: Bool) throws {
        let store = threads.store
        let denied = UsageError(message: "An owner conversation or an authorized message request is required.")
        guard !asOwner || settings.sendAsOwner else { throw UsageError(message: "Sending as owner is disabled.") }
        if let action = try store.latestBlockRules(threadId: thread)?.outboundAction, action != .workNow { throw denied }
        guard let link = try store.slackThread(threadId: thread) else { return }
        guard link.teamId == identity.team else { throw denied }
        if try store.ownerInput(link, settings: settings) { return }
        guard !asOwner, link.origin == .request else { throw denied }
        let request = try store.latestSlackRequest(threadId: thread)
        guard settings.capabilities.requests.resolve(requester: request.requester, channel: link.channelId,
                                                     workType: .message).action == .now else { throw denied }
    }

    func publish(_ publication: Publication) async throws -> String {
        let thread = try threads.requireThread(publication.thread).id
        let settings = try account.currentSettings(identity)
        guard settings.capabilities.postFirst else { throw UsageError(message: "Posting first is disabled.") }
        try authorize(thread, settings: settings, asOwner: publication.asOwner)
        let sender = publication.asOwner ? try await account.checkUser(identity, api: api) : token
        let target = publication.channel
        let channel: String
        if target.hasPrefix("#") { channel = try await namedChannel(target, includePublic: true).id }
        else if SlackSettings.isMemberID(target) { channel = try await api.openDirect(user: target, token: token) }
        else if SlackRequestPolicy.isConversationID(target) { channel = target }
        else { throw UsageError(message: "Expected a Slack channel or member.") }
        guard try account.currentSettings(identity) == settings else { throw UsageError(message: "Settings changed.") }
        try authorize(thread, settings: settings, asOwner: publication.asOwner)
        let text = SlackContent.redacted(publication.text)
        let ts = try await api.post(text, channel: channel, threadTs: nil, token: sender)
        let message = DockMessage(id: UUID().uuidString, threadId: thread, role: .dori,
                                  text: text, source: .slack, createdAt: Date())
        try threads.store.recordPublication(message, destination: .init(target: target, channel: channel),
                                            post: .init(timestamp: ts, asOwner: publication.asOwner))
        let permalink: String
        do {
            permalink = try await SlackContent.redacted(api.permalink(channel: channel, ts: ts, token: token))
            try threads.store.write("UPDATE messages SET evidence=? WHERE id=?",
                                    [.text(try modeJSON([permalink])), .text(message.id)])
        } catch {
            throw UsageError(message: "Posted to \(channel) at \(ts); permalink unavailable. Do not resend.")
        }
        return try modeJSON(["channel": channel, "ts": ts, "permalink": permalink])
    }

    func edit(thread reference: String, key: ThreadStore.PostKey, text: String) async throws {
        let thread = try threads.requireThread(reference).id
        let settings = try account.currentSettings(identity)
        guard settings.capabilities.editOwnMessages else { throw UsageError(message: "Editing is disabled.") }
        try authorize(thread, settings: settings, asOwner: false)
        guard let post = try threads.store.appPosts(key: key, limit: 1).first else {
            throw UsageError(message: "Only messages this app posted can be edited.")
        }
        let safe = SlackContent.redacted(text)
        try await api.update(channel: post.channel, ts: post.ts, text: safe, token: token)
        try threads.store.recordEdit(id: post.id, text: safe)
        try threads.store.appendMessage(.init(id: UUID().uuidString, threadId: thread, role: .dori,
                                              text: "Edited \(post.channel) \(post.ts): \(safe)", source: .slack, createdAt: Date()))
    }
}
