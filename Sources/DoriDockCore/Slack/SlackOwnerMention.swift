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
    public var groups = SlackGroupMentions()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        ownerUserId = try c.decodeIfPresent(String.self, forKey: .ownerUserId)
        ownerUserName = try c.decodeIfPresent(String.self, forKey: .ownerUserName)
        channels = try c.decodeIfPresent(SlackChannelFilter.self, forKey: .channels) ?? channels
        groups = try c.decodeIfPresent(SlackGroupMentions.self, forKey: .groups) ?? groups
    }

    func validate() throws {
        if enabled && ownerUserId == nil { throw SettingsValidationError.missingSlackOwner }
        if let ownerUserId, !SlackSettings.isMemberID(ownerUserId) { throw SettingsValidationError.invalidSlackMember }
        if case .selected(let ids) = channels, !ids.allSatisfy(SlackSettings.isChannelID) {
            throw SettingsValidationError.invalidSlackChannel
        }
        guard groups.userGroups.allSatisfy({ $0.wholeMatch(of: /S[A-Z0-9]+/) != nil }) else {
            throw SettingsValidationError.invalidSlackGroup
        }
    }
}
