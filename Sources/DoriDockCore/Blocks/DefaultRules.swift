public enum DefaultRule: String, CaseIterable, Sendable {
    case app = "default.app-mention", owner = "default.owner-mention", post = "default.post-reply"
    case command = "default.owner-command", work = "default.work-request"
}

// A displayed rule can collapse different live settings into the same value.
enum DefaultRuleSnapshot: Codable, Hashable, Sendable {
    case command(directMessage: Bool, appMention: Bool)
    case owner(enabled: Bool, reply: SlackOwnerReplyMode?)
    case work(SlackRequestPolicy.Action)

    init?(original: DockRule?, proposed: DockRule?, slack: SlackSettings?) {
        guard let original, let proposed, let slack,
              let key = DefaultRule(rawValue: original.id) else { return nil }
        switch key {
        case .command where original.enabled != proposed.enabled:
            let routes = slack.capabilities.ownerCommands
            self = .command(directMessage: routes.directMessage, appMention: routes.appMention)
        case .owner where original.enabled != proposed.enabled || original.action != proposed.action:
            self = .owner(enabled: slack.ownerMention.enabled, reply: slack.ownerMode.replyMode)
        case .work where original.actionName != proposed.actionName:
            self = .work(slack.capabilities.requests.defaultAction)
        default: return nil
        }
    }
}

extension DockBlocks {
    func enabled(_ rule: DefaultRule) -> Bool { defaults[rule.rawValue]?.enabled ?? true }

    func defaultRules(_ slack: SlackSettings?) -> [DockRule] {
        let commands = slack?.capabilities.ownerCommands
        let work = slack?.capabilities.requests.defaultAction ?? .todo
        func rule(_ key: DefaultRule, _ name: String, _ kind: DockEventKind, _ action: DockRuleAction,
                  on: Bool? = nil) -> DockRule {
            DockRule(id: key.rawValue, name: name, enabled: on ?? enabled(key), when: kind, action: action,
                     placement: defaults[key.rawValue]?.placement ?? (key == .post ? .original : .slackDori))
        }
        var request = rule(.work, "Work request", .appMention, work == .now ? .workNow : .todo)
        if work == .decline { request.declinesWork = true }
        return [
            rule(.app, "App mention", .appMention, .reply),
            rule(.owner, "Owner mention", .ownerMention,
                 slack?.ownerMode.replyMode == .answerAndNotify ? .reply : .notifyOnly,
                 on: slack?.ownerMention.enabled ?? false),
            rule(.post, "Post reply", .postReply, .workNow),
            rule(.command, "Owner command", .ownerCommand, .workNow,
                 on: commands?.directMessage == true || commands?.appMention == true),
            request,
        ]
    }
}

extension DoriProfile {
    public var defaultRules: [DockRule] { (blocks ?? .init()).defaultRules(slack) }
    public var rules: [DockRule] { defaultRules + (blocks?.rules ?? []) }

    /// Only the requested knobs change. A placement edit must not enable a disabled command route.
    public mutating func setDefaultRule(_ key: DefaultRule, enabled: Bool? = nil,
                                        action: String? = nil, placement: DockPlacement? = nil) throws {
        let invalid = UsageError(message: "Unsupported default rule change or Slack is not attached.")
        var override = blocks?.defaults[key.rawValue] ?? .init()
        override.placement = placement ?? override.placement
        if let action {
            guard slack != nil else { throw invalid }
            switch (key, action) {
            case (.owner, "notifyOnly"): slack?.ownerMode.replyMode = .notifyOnly
            case (.owner, "reply"): slack?.ownerMode.replyMode = .answerAndNotify
            case (.work, "workNow"): slack?.capabilities.requests.defaultAction = .now
            case (.work, "todo"): slack?.capabilities.requests.defaultAction = .todo
            case (.work, "decline"): slack?.capabilities.requests.defaultAction = .decline
            default: throw invalid
            }
        }
        if let enabled {
            switch key {
            case .owner, .command:
                guard slack != nil else { throw invalid }
                if key == .owner { slack?.ownerMention.enabled = enabled }
                else {
                    slack?.capabilities.ownerCommands.directMessage = enabled
                    slack?.capabilities.ownerCommands.appMention = enabled
                }
            case .app, .work, .post: override.enabled = enabled
            }
        }
        if override != .init() {
            if blocks == nil { blocks = .init() }
            blocks?.defaults[key.rawValue] = override
        }
    }
}
