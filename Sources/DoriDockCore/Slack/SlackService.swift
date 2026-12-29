import Foundation

struct SlackService: Sendable {
    let account: SlackAccount
    let api: SlackAPI
    let identity: SlackAccount.Identity
    let threads: ThreadService
    private let token: String
    private var settings: SlackSettings { account.settings }

    init(account: SlackAccount, api: SlackAPI, omo: OmoClient = OmoClient()) async throws {
        guard account.settings.enabled else { throw UsageError(message: "Slack is disabled.") }
        self.account = account
        self.api = api
        token = try account.token(.bot)
        identity = try await account.identity(api: api)
        threads = try ThreadService(profile: account.profile, paths: account.paths, omo: omo)
    }

    private func permits(_ user: SlackUser, id: String) -> Bool {
        guard user.deleted != true, user.isBot != true else { return false }
        switch settings.whoCanAsk {
        case .members:
            return user.isRestricted != true && user.isUltraRestricted != true && user.isStranger != true
                && (user.teamId == nil || user.teamId == identity.team)
        case .membersAndGuests:
            return user.isStranger != true && (user.teamId == nil || user.teamId == identity.team)
        case .selectedPeople(let ids): return ids.contains(id)
        }
    }

    private enum OwnerReplyScope {
        case nonRoot
        case after(Double)
    }

    private func ownerReplied(_ owner: String, scope: OwnerReplyScope, in query: SlackAPI.History) async throws -> Bool {
        let messages = try await api.history(query, token: token)
        return messages.contains { message in
            guard message.user == owner else { return false }
            switch scope {
            case .nonRoot: return message.ts != query.thread
            case .after(let time): return (message.ts.flatMap(Double.init) ?? 0) > time
            }
        }
    }

    func ingest(_ event: SlackEvent, history: SlackChannel? = nil) async throws {
        guard let channel = history?.id ?? event.channel, channel.wholeMatch(of: /[CDG][A-Z0-9]+/) != nil,
              let ts = event.ts, ts.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              let user = event.user, SlackSettings.isMemberID(user), user != identity.bot,
              event.botId == nil, event.subtype != "bot_message" else { return }
        let direct = history?.direct ?? (event.channelType == "im")
        let threadTs = event.threadTs ?? ts
        guard threadTs.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              direct == channel.hasPrefix("D"), event.channelType != "mpim", history?.isMpim != true,
              event.type == "message" || event.type == "app_mention" else { return }
        let destination = history ?? SlackChannel(id: channel, name: nil, isMember: nil, isIm: direct, isMpim: nil)
        var live = identity.verified
        live.ownerMention = try account.currentSettings(identity).ownerMention
        lazy var candidate = SlackRouting(event: event, channel: destination, settings: live)
        let activity = ThreadStore.SlackActivity(team: identity.team, channel: channel, root: threadTs, ts: ts)
        let firstReply = try threads.store.noteSlackActivity(activity) { candidate?.via == .followUp }
        guard event.subtype == nil, let route = candidate, route.via != .followUp || firstReply != nil else { return }
        guard try !threads.store.hasSeenSlack(channelId: channel, ts: ts) else { return }
        let sender = try await api.user(user, token: token)
        guard permits(sender, id: user) else { return }
        let name: String
        if direct { name = "DM" }
        else if let known = history?.name { name = known }
        else {
            let info = try await api.channel(channel, token: token)
            guard info.id == channel, info.isMember != false, info.isMpim != true else { return }
            name = info.name ?? channel
        }
        if route.via == .followUp {
            let query = SlackAPI.History(channel: channel, thread: threadTs)
            guard let owner = live.ownerMention.ownerUserId,
                  try await !ownerReplied(owner, scope: .nonRoot, in: query) else { return }
        }
        let permalink = try await api.permalink(channel: channel, ts: ts, token: token)
        let link = SlackThread(threadId: UUID().uuidString, teamId: identity.team, channelId: channel,
                               channelName: SlackContent.redacted(name), threadTs: threadTs, requesterId: user,
                               requesterName: SlackContent.redacted(sender.label ?? user),
                               permalink: SlackContent.redacted(permalink), createdAt: Date())
        try Task.checkCancellation()
        guard try account.currentSettings(identity).ownerMention == live.ownerMention else { return }
        let request = SlackRequest(link: link, ts: ts, text: route.text, via: route.via, mention: route.mention,
                                   ownerName: route.mention == nil ? nil : SlackContent.redacted(settings.ownerName))
        try threads.store.recordSlackRequest(request) { message in
            let line = InboundLine(doriId: account.profile.id, message: message, slackUser: user, channel: channel)
            try threads.deliver(line, message: message, journal: nil)
        }
        try threads.store.advanceSlackCursor(channelId: channel, ts: ts)
    }

    func catchUp() async throws {
        let since = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Date().timeIntervalSince1970)
        for channel in try await api.channels(scope: settings.readScope, token: token) {
            guard channel.id.wholeMatch(of: /[CDG][A-Z0-9]+/) != nil,
                  channel.isMpim != true, channel.isMember != false,
                  !channel.direct || settings.readScope == .invitedChannelsAndDirectMessages else { continue }
            if settings.catchUpWhenOffline, let cursor = try threads.store.slackCursor(channelId: channel.id) {
                let query = SlackAPI.History(channel: channel.id, oldest: cursor)
                for message in try await api.history(query, token: token) {
                    try await ingest(message, history: channel)
                }
            }
            try Task.checkCancellation()
            try threads.store.advanceSlackCursor(channelId: channel.id, ts: since)
        }
    }

    struct Reply {
        let thread, text: String
        let todo: String?
        let asOwner: Bool
    }

    func reply(_ reply: Reply) async throws {
        guard reply.todo == nil || settings.allowWorkRequests else {
            throw UsageError(message: "Slack work requests are disabled.")
        }
        guard !reply.asOwner || settings.sendAsOwner else {
            throw UsageError(message: "Sending as owner is disabled.")
        }
        let id = try threads.requireThread(reply.thread).id
        guard let link = try threads.store.slackThread(threadId: id), link.teamId == identity.team else {
            throw UsageError(message: "This thread has no Slack link in this workspace.")
        }
        let request = try threads.store.latestSlackRequest(threadId: id)
        guard !reply.asOwner || request.via == .app else {
            throw UsageError(message: "Answer this request as the Slack app, never --as-owner.")
        }
        let live = try account.currentSettings(identity)
        let behavior = SlackModeResolution(live.modes, via: request.via, channel: link.channelId)
        if behavior.requiresOwnerResponse, reply.todo == nil, !request.ownerResponded {
            throw UsageError(message: "Notify only: wait for the owner to respond in this dock thread.")
        }
        if behavior.stayOutWhenOwnerReplied {
            guard let owner = live.ownerMention.ownerUserId, let ts = request.timestamp else {
                throw UsageError(message: "Cannot verify whether the owner already replied.")
            }
            let query = SlackAPI.History(channel: link.channelId, thread: link.threadTs)
            let scope: OwnerReplyScope = request.via == .followUp ? .nonRoot : .after(ts)
            if try await ownerReplied(owner, scope: scope, in: query) {
                throw UsageError(message: "The owner already replied in this Slack thread.")
            }
        }
        let sender = reply.asOwner ? try await account.checkUser(identity, api: api) : token
        guard try threads.store.latestSlackRequest(threadId: id).id == request.id,
              try account.currentSettings(identity) == live else {
            throw UsageError(message: "The request or settings changed. Read the thread policy again.")
        }
        try Task.checkCancellation()
        let timestamp = try await api.post(reply.text, in: link, token: sender)
        try threads.store.recordSlackReply(
            DockMessage(id: UUID().uuidString, threadId: id, role: .dori, text: reply.text,
                        source: .slack, createdAt: Date()), todo: reply.todo,
            post: .init(timestamp: timestamp, asOwner: reply.asOwner)
        )
    }

    func read(channel target: String, thread: String?, limit: Int) async throws -> String {
        let denied = UsageError(message: "Slack conversation outside the bot's allowed memberships.")
        let channel: SlackChannel
        if target.hasPrefix("#") {
            let channels = try await api.channels(scope: settings.readScope, token: token)
            guard let match = channels.first(where: { $0.name == String(target.dropFirst()) }) else { throw denied }
            channel = match
        } else {
            guard target.wholeMatch(of: /[CDG][A-Z0-9]+/) != nil else { throw denied }
            do { channel = try await api.channel(target, token: token) }
            catch SlackError.api("channel_not_found"), SlackError.api("not_in_channel") { throw denied }
            guard channel.id == target else { throw denied }
        }
        guard channel.isMpim != true, channel.isMember != false else { throw denied }
        if channel.direct {
            guard settings.readScope == .invitedChannelsAndDirectMessages else { throw denied }
        }
        if !target.hasPrefix("#"), channel.isMember == nil {
            let joined = try await api.channels(scope: settings.readScope, token: token)
            guard joined.contains(where: { $0.id == channel.id }) else { throw denied }
        }
        var lines: [String] = []
        var names: [String: String] = [:]
        let query = SlackAPI.History(channel: channel.id, thread: thread, limit: limit)
        for message in try await api.history(query, token: token) {
            guard let ts = message.ts, let seconds = Double(ts), seconds.isFinite, let text = message.text else { continue }
            var name = message.botId ?? "unknown"
            if let user = message.user {
                if names[user] == nil { names[user] = try await api.user(user, token: token).label ?? user }
                name = names[user] ?? user
            }
            let date = Date(timeIntervalSince1970: seconds).ISO8601Format()
            let json = String(decoding: try JSONEncoder().encode(SlackContent.redacted(text)), as: UTF8.self)
            let suffix = message.threadTs.map { " thread=\(SlackContent.redacted($0))" } ?? ""
            let label = SlackContent.redacted(name).split(whereSeparator: \.isNewline).joined(separator: " ")
            lines.append("\(date) \(label) \(json)\(suffix)")
        }
        return lines.joined(separator: "\n")
    }
}
