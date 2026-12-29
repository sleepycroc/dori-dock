import Foundation

public enum SlackAudience: Codable, Hashable, Sendable {
    case everyone, members, membersAndGuests, selectedPeople([String])
}

public enum SlackReadScope: String, Codable, Sendable, CaseIterable {
    case invitedChannelsAndDirectMessages, invitedChannelsOnly, publicChannels
}

public struct SlackSharing: Codable, Hashable, Sendable {
    public var workInProgress = true
    public var pullRequests = true
    public var deployStatus = true
    public var nextSteps = true
    public var conversationText = false
    public var customerData = false

    public init() {}
}

public struct SlackSettings: Codable, Hashable, Sendable {
    public var enabled = true
    public var appName: String
    public var ownerName: String
    public var teamId: String?
    public var teamName: String?
    public var appId: String?
    public var botUserId: String?
    public var whoCanAsk: SlackAudience = .everyone
    public var capabilities = SlackCapabilities()
    private enum Legacy: CodingKey { case allowWorkRequests }
    public var allowWorkRequests: Bool {
        get { capabilities.requests.defaultAction != .decline }
        set {
            if !newValue { capabilities.requests.defaultAction = .decline }
            else if capabilities.requests.defaultAction == .decline { capabilities.requests.defaultAction = .todo }
        }
    }
    public var sharing = SlackSharing()
    public var readScope: SlackReadScope = .invitedChannelsAndDirectMessages
    public var sendAsOwner = false
    public var catchUpWhenOffline = true
    public var ownerMention = SlackOwnerMention()
    public var modes: [SlackMode] = [.ownerDefault]
    var pendingModes: [PendingMode] = []
    var pendingSettings: [PendingSettings] = []

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(appName: try c.decode(String.self, forKey: .appName),
                  ownerName: try c.decode(String.self, forKey: .ownerName))
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? enabled
        teamId = try c.decodeIfPresent(String.self, forKey: .teamId)
        teamName = try c.decodeIfPresent(String.self, forKey: .teamName)
        appId = try c.decodeIfPresent(String.self, forKey: .appId)
        botUserId = try c.decodeIfPresent(String.self, forKey: .botUserId)
        whoCanAsk = try c.decodeIfPresent(SlackAudience.self, forKey: .whoCanAsk) ?? .members
        if c.contains(.capabilities) {
            capabilities = try c.decodeIfPresent(SlackCapabilities.self, forKey: .capabilities) ?? capabilities
        } else {
            let legacy = try decoder.container(keyedBy: Legacy.self)
            allowWorkRequests = try legacy.decodeIfPresent(Bool.self, forKey: .allowWorkRequests) ?? true
        }
        sharing = try c.decodeIfPresent(SlackSharing.self, forKey: .sharing) ?? sharing
        readScope = try c.decodeIfPresent(SlackReadScope.self, forKey: .readScope) ?? readScope
        sendAsOwner = try c.decodeIfPresent(Bool.self, forKey: .sendAsOwner) ?? sendAsOwner
        catchUpWhenOffline = try c.decodeIfPresent(Bool.self, forKey: .catchUpWhenOffline) ?? catchUpWhenOffline
        ownerMention = try c.decodeIfPresent(SlackOwnerMention.self, forKey: .ownerMention) ?? ownerMention
        if c.contains(.modes) {
            let saved = (try? c.decode([SavedMode].self, forKey: .modes)) ?? []
            var ids = Set<String>()
            modes = saved.compactMap(\.mode).filter { ids.insert($0.id).inserted }
            if !modes.contains(where: \.builtIn) { modes.insert(.ownerDefault, at: 0) }
        } else if let legacy = try? c.decode(LegacyMentionBehavior.self, forKey: .ownerMention) {
            modes = [legacy.mode]
        }
        pendingModes = ((try? c.decode([PendingMode].self, forKey: .pendingModes)) ?? []).filter(\.valid)
        pendingSettings = ((try? c.decode([PendingSettings].self, forKey: .pendingSettings)) ?? []).filter(\.valid)
    }

    public init(appName: String, ownerName: String) {
        self.appName = appName
        self.ownerName = ownerName
    }

    static func isMemberID(_ id: String) -> Bool {
        id.wholeMatch(of: /[UW][A-Z0-9]+/) != nil
    }
}
