import Foundation

public enum SlackAudience: Codable, Hashable, Sendable {
    case members, membersAndGuests, selectedPeople([String])
}

public enum SlackReadScope: String, Codable, Sendable, CaseIterable {
    case invitedChannelsAndDirectMessages, invitedChannelsOnly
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
    public var whoCanAsk: SlackAudience = .members
    public var allowWorkRequests = true
    public var sharing = SlackSharing()
    public var readScope: SlackReadScope = .invitedChannelsAndDirectMessages
    public var sendAsOwner = false
    public var catchUpWhenOffline = true

    public init(appName: String, ownerName: String) {
        self.appName = appName
        self.ownerName = ownerName
    }

    static func isMemberID(_ id: String) -> Bool {
        id.wholeMatch(of: /[UW][A-Z0-9]+/) != nil
    }
}
