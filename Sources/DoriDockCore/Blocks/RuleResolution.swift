import Foundation

extension DockRule {
    var canonicalOrigins: [String]? {
        guard when.rawValue.hasPrefix("github.") else { return conditions.origins }
        return conditions.origins?.map { $0.lowercased() }
    }

    var normalizedOriginsRule: Self {
        var rule = self
        rule.conditions.origins = canonicalOrigins
        return rule
    }

    func matches(_ event: SourceEvent) -> Bool {
        let origin = event.source == .github ? event.container.lowercased() : event.container
        guard enabled, when == event.kind,
              conditions.senders?.contains(event.senderId) != false,
              canonicalOrigins?.contains(origin) != false else { return false }
        switch (conditions.requester, event.requester) {
        case (nil, _), (.owner, .owner), (.other, .other): return true
        default: return false
        }
    }
}

struct RuleResolution: Codable, Equatable {
    let ids: [String]
    let action: DockRuleAction
    let placement: DockPlacement
    let conflict: String?
    let ceiling: DockRuleAction?
    let instructions: [String]

    init(defaults: [DockRule], matching: [DockRule], baseline: DockRuleAction) {
        let all = defaults + matching
        ids = all.map(\.id)
        let limit = DockRuleAction.allCases.first { action in matching.contains { $0.action == action } }
        ceiling = limit
        let chosen = DockRuleAction.allCases.first { $0 == baseline || $0 == limit } ?? baseline
        let destination = DockPlacement.allCases.last { p in all.contains { $0.placement == p } } ?? .slackDori
        action = chosen
        placement = destination
        instructions = matching.map(\.does).filter { !$0.isEmpty }
        // Prefer naming the two owner-authored rules over an implicit default.
        let votes = matching + defaults
        if !matching.isEmpty, let first = votes.first,
           let other = votes.first(where: { $0.action != first.action || $0.placement != first.placement }) {
            conflict = "Rules \(first.name) and \(other.name) disagree; used \(chosen.rawValue)/\(destination.rawValue)."
        } else { conflict = nil }
    }

    var policy: String {
        guard ceiling != nil else { return "" }
        let lines = ["Rules: \(action.rawValue)/\(placement.rawValue). Apply only within the current Slack policy."]
            + [conflict].compactMap { $0 } + instructions.map { "Owner rule: \(SlackContent.redacted($0))" }
        return "\n" + lines.joined(separator: "\n")
    }

    func workInstruction(_ current: SlackRequestPolicy.Action) -> String {
        guard ceiling != nil, current != .decline else { return current.rawValue }
        if action == .notifyOnly { return action.rawValue }
        if current == .todo || action == .todo { return "todo" }
        return action == .workNow ? current.rawValue : action.rawValue
    }

    // Defaults alone leave Slack's existing reply and publication exceptions intact.
    var outboundAction: DockRuleAction? {
        ceiling != nil || conflict != nil ? action : nil
    }

    func checkReply(todo: Bool) throws {
        guard let outboundAction else { return }
        switch outboundAction {
        case .reply, .workNow: return
        case .todo where todo: return
        default: throw UsageError(message: "Rules require \(action.rawValue). Wait for the owner.")
        }
    }
}

extension DockBlocks {
    func resolve(_ event: SourceEvent, via: SlackVia, settings: SlackSettings) -> RuleResolution {
        var kinds = [event.kind]
        if via == .both { kinds.append(.ownerMention) }
        let matching = rules.filter { rule in
            kinds.contains { kind in
                var candidate = event
                candidate.kind = kind
                return rule.matches(candidate)
            }
        }
        let continuing = event.kind == .postReply || via == .ownerCommand
        let defaults = defaultRules(settings).filter { rule in
            guard rule.enabled else { return false }
            if rule.id == DefaultRule.work.rawValue { return !continuing }
            return kinds.contains(rule.when)
        }
        let mode = SlackModeResolution(settings.modes, via: via, channel: event.container)
        let work = settings.capabilities.requests.resolve(requester: event.senderId, channel: event.container, workType: nil)
        let baseline: DockRuleAction
        if continuing { baseline = .workNow }
        else if mode.requiresOwnerResponse || work.action == .decline { baseline = .notifyOnly }
        else { baseline = work.action == .todo ? .todo : .workNow }
        return RuleResolution(defaults: defaults, matching: matching, baseline: baseline)
    }
}

extension ThreadStore {
    func latestBlockRules(threadId: String) throws -> RuleResolution? {
        try readRows("""
            SELECT block_rules FROM messages WHERE thread_id=? AND role IN ('requester','owner')
            ORDER BY created_at DESC,rowid DESC LIMIT 1
            """, [.text(threadId)]) { row in
            try row.text(0).map { try JSONDecoder().decode(RuleResolution.self, from: Data($0.utf8)) }
        }.first ?? nil
    }
}
