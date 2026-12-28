import Foundation

public enum SlackChannelFilter: Codable, Hashable, Sendable {
    case allInvited, selected([String])
}

public enum SlackOwnerReplyMode: String, Codable, Sendable, CaseIterable {
    case notifyOnly, answerAndNotify
}

public enum SlackLookupDepth: String, Codable, Sendable, CaseIterable {
    case knownContext, lookUp
}

public enum SlackHandoff: String, Codable, Sendable, CaseIterable {
    case passAsIs, firstAnalysis, firstDraft
}

public struct SlackGroupMentions: Codable, Hashable, Sendable {
    public var here = false
    public var channel = false
    public var userGroups: [String] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        here = try c.decodeIfPresent(Bool.self, forKey: .here) ?? here
        channel = try c.decodeIfPresent(Bool.self, forKey: .channel) ?? channel
        userGroups = try c.decodeIfPresent([String].self, forKey: .userGroups) ?? userGroups
    }
}

public struct SlackOwnerMention: Codable, Hashable, Sendable {
    public var enabled = false
    public var ownerUserId: String?
    public var ownerUserName: String?
    public var channels: SlackChannelFilter = .allInvited
    public var channelReplyModes: [String: SlackOwnerReplyMode] = [:]
    public var groups = SlackGroupMentions()
    public var replyMode: SlackOwnerReplyMode = .notifyOnly
    public var lookup: SlackLookupDepth = .lookUp
    public var handoff: SlackHandoff = .firstAnalysis
    public var draftNeedsOwnerOK = true
    public var stayOutWhenOwnerReplied = true
    public var answerOnceWhenBothMentioned = true
    public var rules = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        ownerUserId = try c.decodeIfPresent(String.self, forKey: .ownerUserId)
        ownerUserName = try c.decodeIfPresent(String.self, forKey: .ownerUserName)
        channels = try c.decodeIfPresent(SlackChannelFilter.self, forKey: .channels) ?? channels
        channelReplyModes = try c.decodeIfPresent([String: SlackOwnerReplyMode].self, forKey: .channelReplyModes)
            ?? channelReplyModes
        groups = try c.decodeIfPresent(SlackGroupMentions.self, forKey: .groups) ?? groups
        replyMode = try c.decodeIfPresent(SlackOwnerReplyMode.self, forKey: .replyMode) ?? replyMode
        lookup = try c.decodeIfPresent(SlackLookupDepth.self, forKey: .lookup) ?? lookup
        handoff = try c.decodeIfPresent(SlackHandoff.self, forKey: .handoff) ?? handoff
        draftNeedsOwnerOK = try c.decodeIfPresent(Bool.self, forKey: .draftNeedsOwnerOK) ?? draftNeedsOwnerOK
        stayOutWhenOwnerReplied = try c.decodeIfPresent(Bool.self, forKey: .stayOutWhenOwnerReplied)
            ?? stayOutWhenOwnerReplied
        answerOnceWhenBothMentioned = try c.decodeIfPresent(Bool.self, forKey: .answerOnceWhenBothMentioned)
            ?? answerOnceWhenBothMentioned
        if let savedRules = try c.decodeIfPresent(String.self, forKey: .rules),
           !SlackContent.containsToken(savedRules) {
            rules = savedRules
        }
    }

    public func replyMode(for channelId: String) -> SlackOwnerReplyMode {
        channelReplyModes[channelId] ?? replyMode
    }

    func validate() throws {
        if enabled && ownerUserId == nil { throw SettingsValidationError.missingSlackOwner }
        if let ownerUserId, !SlackSettings.isMemberID(ownerUserId) { throw SettingsValidationError.invalidSlackMember }
        var ids = Array(channelReplyModes.keys)
        if case .selected(let selected) = channels { ids += selected }
        guard ids.allSatisfy({ $0.wholeMatch(of: /[CG][A-Z0-9]+/) != nil }) else {
            throw SettingsValidationError.invalidSlackChannel
        }
        guard groups.userGroups.allSatisfy({ $0.wholeMatch(of: /S[A-Z0-9]+/) != nil }) else {
            throw SettingsValidationError.invalidSlackGroup
        }
        guard rules.count <= 2000 else { throw SettingsValidationError.slackRulesTooLong }
        guard !SlackContent.containsToken(rules) else { throw SettingsValidationError.slackTokenInRules }
    }
}
