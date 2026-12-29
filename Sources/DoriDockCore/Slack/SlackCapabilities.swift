import Foundation

public enum SlackWorkType: String, Codable, CaseIterable, Sendable {
    case code, mergeDeploy = "merge-deploy", lane, message, settings, other
}

public struct SlackCapabilities: Codable, Hashable, Sendable {
    public struct OwnerCommands: Codable, Hashable, Sendable {
        public var directMessage = true
        public var appMention = true
        public var untaggedChannel = false

        public init() {}

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            directMessage = try c.decodeIfPresent(Bool.self, forKey: .directMessage) ?? directMessage
            appMention = try c.decodeIfPresent(Bool.self, forKey: .appMention) ?? appMention
            untaggedChannel = try c.decodeIfPresent(Bool.self, forKey: .untaggedChannel) ?? untaggedChannel
        }
    }

    public var ownerCommands = OwnerCommands()
    public var postFirst = true
    public var editOwnMessages = true
    public var receipt = true
    public var settingsFromSlack = true
    public var requests = SlackRequestPolicy()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ownerCommands = try c.decodeIfPresent(OwnerCommands.self, forKey: .ownerCommands) ?? ownerCommands
        postFirst = try c.decodeIfPresent(Bool.self, forKey: .postFirst) ?? postFirst
        editOwnMessages = try c.decodeIfPresent(Bool.self, forKey: .editOwnMessages) ?? editOwnMessages
        receipt = try c.decodeIfPresent(Bool.self, forKey: .receipt) ?? receipt
        settingsFromSlack = try c.decodeIfPresent(Bool.self, forKey: .settingsFromSlack) ?? settingsFromSlack
        requests = try c.decodeIfPresent(SlackRequestPolicy.self, forKey: .requests) ?? requests
    }
}

public struct SlackRequestPolicy: Codable, Hashable, Sendable {
    public enum Action: String, Codable, CaseIterable, Sendable {
        case now, todo, decline
    }

    public var defaultAction: Action = .todo
    public var people: [String: Action] = [:]
    public var channels: [String: Action] = [:]
    public var workTypes: [String: Action] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        defaultAction = try c.decodeIfPresent(Action.self, forKey: .defaultAction) ?? defaultAction
        people = try c.decodeIfPresent([String: Action].self, forKey: .people) ?? people
        channels = try c.decodeIfPresent([String: Action].self, forKey: .channels) ?? channels
        workTypes = try c.decodeIfPresent([String: Action].self, forKey: .workTypes) ?? workTypes
    }

    public static func isRequesterID(_ id: String) -> Bool { id.wholeMatch(of: /[UWB][A-Z0-9]+/) != nil }
    public static func isConversationID(_ id: String) -> Bool { id.wholeMatch(of: /[CGD][A-Z0-9]+/) != nil }

    public func validate() throws {
        guard people.keys.allSatisfy(Self.isRequesterID),
              channels.keys.allSatisfy(Self.isConversationID),
              workTypes.keys.allSatisfy({
                  (1...40).contains($0.count) && !$0.contains(where: \.isNewline) && !SlackContent.containsToken($0)
              }) else { throw SettingsValidationError.invalidSlackRequest }
    }
}
