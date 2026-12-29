import Foundation

public enum DockEventKind: String, Codable, CaseIterable, Sendable {
    case appMention = "slack.appMention", ownerMention = "slack.ownerMention"
    case postReply = "slack.postReply", ownerCommand = "slack.ownerCommand", followUp = "slack.followUp"
    case prOpened = "github.pr.opened", prUpdated = "github.pr.updated"
    case prReviewRequested = "github.pr.reviewRequested", prClosed = "github.pr.closed", prMerged = "github.pr.merged"
}

public struct SourceEvent: Codable, Hashable, Sendable {
    public enum Requester: Codable, Hashable, Sendable { case owner(String), other(String), none }
    public var source: DockSource
    public var kind: DockEventKind
    public var senderId, senderName: String
    public var isOwner, isBot: Bool
    public var container, item: String
    public var url: String?
    public var requester: Requester
    public var text: String
}

// Declaration order is the tie breaker: first action and last placement win.
public enum DockRuleAction: String, Codable, CaseIterable, Sendable {
    case notifyOnly, todo, summarize, watch, reply, workNow
}

public enum DockPlacement: String, Codable, CaseIterable, Sendable {
    case slackDori, original, newConversation
}

public struct DockRule: Codable, Hashable, Sendable, Identifiable {
    public enum ConditionsRequester: String, Codable, CaseIterable, Sendable { case owner, other }

    public struct Conditions: Codable, Hashable, Sendable {
        public typealias Requester = ConditionsRequester
        public var senders, origins: [String]?
        public var requester: Requester?
        public init(senders: [String]? = nil, origins: [String]? = nil, requester: Requester? = nil) {
            self.senders = senders
            self.origins = origins
            self.requester = requester
        }
    }

    public var id: String
    public var name: String
    public var enabled: Bool
    public var when: DockEventKind
    public var conditions: Conditions
    public var action: DockRuleAction
    public var placement: DockPlacement
    public var does: String { didSet { does = Self.clean(does) } }
    public var createdAt: Date?
    // Declining a work request is a Slack policy, not a seventh user action.
    public internal(set) var declinesWork: Bool?
    public var actionName: String { declinesWork == true ? "decline" : action.rawValue }

    private static func clean(_ text: String) -> String { String(SlackContent.redacted(text).prefix(500)) }

    public init(id: String = UUID().uuidString.lowercased(), name: String, enabled: Bool = true,
                when: DockEventKind, conditions: Conditions = .init(), action: DockRuleAction,
                placement: DockPlacement = .slackDori, does: String = "", createdAt: Date? = nil) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.when = when
        self.conditions = conditions
        self.action = action
        self.placement = placement
        self.does = Self.clean(does)
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: c.decode(String.self, forKey: .id), name: c.decode(String.self, forKey: .name),
                      enabled: c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
                      when: c.decode(DockEventKind.self, forKey: .when),
                      conditions: c.decodeIfPresent(Conditions.self, forKey: .conditions) ?? .init(),
                      action: c.decode(DockRuleAction.self, forKey: .action),
                      placement: c.decode(DockPlacement.self, forKey: .placement),
                      does: c.decodeIfPresent(String.self, forKey: .does) ?? "",
                      createdAt: c.decodeIfPresent(Date.self, forKey: .createdAt))
        declinesWork = try c.decodeIfPresent(Bool.self, forKey: .declinesWork)
    }
}

public struct DockView: Codable, Hashable, Sendable, Identifiable {
    public struct Filter: Codable, Hashable, Sendable {
        public var placements: [ThreadPlacement]?
        public var statuses: [String]?
        public var sources: [DockSource]?
        public var labels: [String]?
        public var lastDays: Int?
        public init(placements: [ThreadPlacement]? = nil, statuses: [String]? = nil, sources: [DockSource]? = nil,
                    labels: [String]? = nil, lastDays: Int? = nil) {
            self.placements = placements
            self.statuses = statuses
            self.sources = sources
            self.labels = labels
            self.lastDays = lastDays
        }
    }
    public var id, name: String
    public var filter: Filter
    public var groupByLabelPrefix: String?
    public init(id: String = UUID().uuidString.lowercased(), name: String, filter: Filter = .init(),
                groupByLabelPrefix: String? = nil) {
        self.id = id
        self.name = name
        self.filter = filter
        self.groupByLabelPrefix = groupByLabelPrefix
    }
}

public struct CustomStatus: Codable, Hashable, Sendable, Identifiable {
    public var id, name: String
    public init(id: String = UUID().uuidString.lowercased(), name: String) {
        self.id = id
        self.name = name
    }
}

public struct BlockDraft: Codable, Hashable, Sendable, Identifiable {
    enum Change: Codable, Hashable, Sendable {
        case rule(original: DockRule?, proposed: DockRule?, snapshot: DefaultRuleSnapshot?)
        case views(original: [DockView], proposed: [DockView])
        case status(original: CustomStatus?, proposed: CustomStatus?)
    }
    public let id, threadId, summary: String
    let createdAt: Date
    let change: Change
}

public struct DockBlocks: Codable, Hashable, Sendable {
    public struct Override: Codable, Hashable, Sendable {
        public var enabled: Bool?
        public var placement: DockPlacement?
        public init(enabled: Bool? = nil, placement: DockPlacement? = nil) {
            self.enabled = enabled
            self.placement = placement
        }
    }
    public var defaults: [String: Override] = [:]
    public var rules: [DockRule] = []
    public var views: [DockView]?
    public var statuses: [CustomStatus] = []
    public internal(set) var pending: [BlockDraft] = []

    public init() {}
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaults = try c.decodeIfPresent([String: Override].self, forKey: .defaults) ?? [:]
        rules = try c.decodeIfPresent([DockRule].self, forKey: .rules) ?? []
        views = try c.decodeIfPresent([DockView].self, forKey: .views)
        statuses = try c.decodeIfPresent([CustomStatus].self, forKey: .statuses) ?? []
        pending = try c.decodeIfPresent([BlockDraft].self, forKey: .pending) ?? []
    }
}
