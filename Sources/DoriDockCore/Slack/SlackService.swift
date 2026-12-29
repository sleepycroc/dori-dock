import Foundation

struct SlackService: Sendable {
    let account: SlackAccount
    let api: SlackAPI
    let identity: SlackAccount.Identity
    let threads: ThreadService
    let token: String
    let status: @Sendable (SlackStatus) async -> Void

    init(account: SlackAccount, api: SlackAPI, omo: OmoClient = OmoClient(),
         status: @escaping @Sendable (SlackStatus) async -> Void = { _ in }) async throws {
        self.status = status
        guard account.settings.enabled else { throw UsageError(message: "Slack is disabled.") }
        self.account = account
        self.api = api
        token = try account.token(.bot)
        identity = try await account.identity(api: api)
        threads = try ThreadService(profile: account.profile, paths: account.paths, omo: omo)
    }

    private func permits(_ user: SlackUser, id: String, audience: SlackAudience) -> Bool {
        guard user.deleted != true, user.isBot != true || audience == .everyone else { return false }
        switch audience {
        case .everyone: return true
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
        guard event.user != identity.bot, event.subtype == nil || event.subtype == "bot_message",
              identity.botId == nil || identity.botId != event.botId,
              let channel = history?.id ?? event.channel, SlackRequestPolicy.isConversationID(channel),
              let ts = event.ts, ts.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              try !threads.store.hasSlackPost(channel: channel, ts: ts) else { return }
        if let app = identity.verified.appId, event.appId == app || event.botProfile?.appId == app { return }
        let snapshot = try account.currentPolicy(identity)
        var live = snapshot.settings
        live.botUserId = identity.bot
        let bot = event.botId != nil || event.botProfile != nil || event.appId != nil || event.subtype == "bot_message"
        guard !bot || live.whoCanAsk == .everyone else { return }
        let user: String
        if let member = event.user, SlackSettings.isMemberID(member) { user = member }
        else if let id = event.botId, id.wholeMatch(of: /B[A-Z0-9]+/) != nil { user = id }
        else { return }
        let direct = history?.direct ?? (event.channelType == "im")
        let threadTs = event.threadTs ?? ts
        guard threadTs.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil,
              direct == channel.hasPrefix("D"), event.channelType != "mpim", history?.isMpim != true,
              event.type == "message" || event.type == "app_mention" else { return }
        let destination = history ?? SlackChannel(id: channel, name: nil, isMember: nil, isIm: direct, isMpim: nil)
        let postingThread = threadTs != ts && snapshot.blocks.enabled(.post)
            ? try threads.store.postingConversation(channel: channel, root: threadTs) : nil
        let routing = SlackRouting(event: event, channel: destination, settings: live, postReply: postingThread != nil)
        if postingThread == nil && routing?.command == nil {
            let activity = ThreadStore.SlackActivity(team: identity.team, channel: channel, root: threadTs, ts: ts)
            let watched = try threads.store.noteSlackActivity(activity)
            if routing?.via == .followUp && !watched { return }
        }
        guard let route = routing else { return }
        guard try !threads.store.hasSeenSlack(channelId: channel, ts: ts) else { return }
        let label: String
        if route.command != nil { label = live.ownerMention.ownerUserName ?? live.ownerName }
        else if bot { label = event.botProfile?.name ?? event.username ?? event.botId ?? user }
        else {
            let sender = try await api.user(user, token: token)
            guard permits(sender, id: user, audience: live.whoCanAsk) else { return }
            label = sender.label ?? user
        }
        let name: String
        if direct { name = "DM" }
        else if let known = history?.name { name = known }
        else {
            let info = try await api.channel(channel, token: token)
            guard info.id == channel, info.isMember != false, info.isMpim != true else { return }
            name = info.name ?? channel
        }
        if route.via == .followUp && postingThread == nil {
            let query = SlackAPI.History(channel: channel, thread: threadTs)
            guard let owner = live.ownerMention.ownerUserId,
                  try await !ownerReplied(owner, scope: .nonRoot, in: query) else { return }
        }
        let permalink = try await api.permalink(channel: channel, ts: ts, token: token)
        let link = SlackThread(threadId: postingThread ?? UUID().uuidString, teamId: identity.team, channelId: channel,
                               channelName: SlackContent.redacted(name), threadTs: threadTs, requesterId: user,
                               requesterName: SlackContent.redacted(label),
                               permalink: SlackContent.redacted(permalink), createdAt: Date())
        try Task.checkCancellation()
        let (current, blocks) = try account.currentPolicy(identity)
        guard blocks.enabled(.post) == snapshot.blocks.enabled(.post),
              current.ownerMention == live.ownerMention, current.whoCanAsk == live.whoCanAsk,
              current.capabilities.ownerCommands == live.capabilities.ownerCommands, current.readScope == live.readScope else { return }
        let kind: DockEventKind = switch route.via {
        case .app, .both: .appMention
        case .owner: .ownerMention
        case .followUp: postingThread == nil ? .followUp : .postReply
        case .ownerCommand: .ownerCommand
        }
        if kind == .appMention && !blocks.enabled(.app) { return }
        let source = SourceEvent(source: .slack, kind: kind, senderId: user, senderName: link.requesterName,
                                 isOwner: route.command != nil, isBot: bot, container: channel, item: ts,
                                 url: link.permalink, requester: route.command == nil && postingThread == nil
                                    ? .other(user) : .owner(link.threadId),
                                 text: route.text)
        let rules = blocks.resolve(source, via: route.via, settings: current)
        let request = SlackRequest(link: link, ts: ts, text: route.text, via: route.via, mention: route.mention,
                                   ownerName: route.mention == nil ? nil : SlackContent.redacted(live.ownerName),
                                   rules: rules, requesterThread: postingThread)
        let delivered: Bool
        if let command = route.command {
            delivered = try threads.store.recordSlackOwnerCommand(request, command: command) { message, lane, unnamed in
                let line = InboundLine(doriId: account.profile.id, message: message, command: command,
                                       lane: lane, needsTitle: unnamed)
                try threads.deliver(line, message: message, journal: nil)
            }
        } else {
            delivered = try threads.store.recordSlackRequest(request) { message in
                let line = InboundLine(doriId: account.profile.id, message: message, slackUser: user, channel: channel)
                try threads.deliver(line, message: message, journal: nil)
            }
        }
        if delivered && current.capabilities.receipt {
            do { try await api.react(channel: channel, ts: ts, name: "eyes", token: token) }
            catch SlackError.api(let code) { await status(.error("Slack receipt failed: \(code)")) }
            catch { await status(.error("Slack receipt failed: \(SlackError.report(error))")) }
        }
        try threads.store.advanceSlackCursor(channelId: channel, ts: ts)
    }

    func catchUp() async throws {
        let settings = try account.currentSettings(identity)
        let since = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Date().timeIntervalSince1970)
        for channel in try await api.channels(scope: settings.readScope, token: token) {
            guard channel.id.wholeMatch(of: /[CDG][A-Z0-9]+/) != nil,
                  channel.isMpim != true, channel.isMember != false,
                  !channel.direct || settings.readScope != .invitedChannelsOnly else { continue }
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
        var workType: SlackWorkType?
    }

    func reply(_ reply: Reply) async throws {
        let (live, blocks) = try account.currentPolicy(identity)
        guard !reply.asOwner || live.sendAsOwner else {
            throw UsageError(message: "Sending as owner is disabled.")
        }
        let id = try threads.requireThread(reply.thread).id
        guard let link = try threads.store.slackThread(threadId: id), link.teamId == identity.team else {
            throw UsageError(message: "This thread has no Slack link in this workspace.")
        }
        let request = try threads.store.latestSlackRequest(threadId: id)
        // A dock owner response clears the restriction; a held Slack command carries its own.
        let rules = try threads.store.latestBlockRules(threadId: id)
        try rules?.checkReply(todo: reply.todo != nil)
        let resolution = live.capabilities.requests.resolve(requester: request.requester, channel: link.channelId,
                                                           workType: reply.workType)
        guard reply.todo == nil || resolution.action != .decline else {
            throw UsageError(message: "Slack work requests from this requester are declined by settings.")
        }
        guard !reply.asOwner || request.via == .app else {
            throw UsageError(message: "Answer this request as the Slack app, never --as-owner.")
        }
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
        let currentRequest = try threads.store.latestSlackRequest(threadId: id)
        let currentRules = try threads.store.latestBlockRules(threadId: id)
        guard currentRequest.id == request.id,
              currentRules?.outboundAction == nil || currentRules == rules,
              try account.currentPolicy(identity) == (live, blocks) else {
            throw UsageError(message: "The request or settings changed. Read the thread policy again.")
        }
        try Task.checkCancellation()
        let text = SlackContent.redacted(reply.text)
        let timestamp = try await api.post(text, in: link, token: sender)
        try threads.store.recordSlackReply(
            DockMessage(id: UUID().uuidString, threadId: id, role: .dori, text: text,
                        source: .slack, createdAt: Date()), todo: reply.todo.map(SlackContent.redacted),
            post: .init(timestamp: timestamp, asOwner: reply.asOwner),
            pullOut: blocks.enabled(.app) && blocks.enabled(.work)
        )
    }

    func read(channel target: String, thread: String?, limit: Int) async throws -> String {
        let settings = try account.currentSettings(identity)
        let denied = UsageError(message: "Slack conversation outside the bot's allowed memberships.")
        let channel: SlackChannel
        if target.hasPrefix("#") {
            channel = try await namedChannel(target, includePublic: settings.readScope == .publicChannels)
        } else {
            guard target.wholeMatch(of: /[CDG][A-Z0-9]+/) != nil else { throw denied }
            do { channel = try await api.channel(target, token: token) }
            catch SlackError.api("channel_not_found"), SlackError.api("not_in_channel") { throw denied }
            guard channel.id == target else { throw denied }
        }
        guard channel.isMpim != true, !channel.direct || settings.readScope != .invitedChannelsOnly else { throw denied }
        var member = channel.isMember ?? target.hasPrefix("#")
        if !member, channel.isMember == nil {
            let joined = try await api.channels(scope: settings.readScope, token: token)
            member = joined.contains(where: { $0.id == channel.id })
        }
        if !member {
            guard settings.readScope == .publicChannels, channel.id.hasPrefix("C"), channel.isPrivate == false,
                  !channel.direct else { throw denied }
            try await api.join(channel: channel.id, token: token)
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
