import Foundation

public struct SlackMember: Identifiable, Hashable, Sendable {
    public let id, label: String
}

public struct SlackInvitedChannel: Identifiable, Hashable, Sendable {
    public let id, name: String
}

public struct SlackUserGroup: Identifiable, Hashable, Sendable {
    public let id, name, handle: String
}

extension SlackAccount {
    public func lookupMember(_ id: String, api: SlackAPI = SlackAPI()) async throws -> SlackMember {
        guard SlackSettings.isMemberID(id), id != settings.botUserId, id != "USLACKBOT" else {
            throw SlackError.inactiveMember
        }
        guard let team = settings.teamId, !team.isEmpty else { throw SlackError.identityMismatch }
        let member = try await api.user(id, token: token(.bot))
        guard member.id == id, member.teamId == team else { throw SlackError.identityMismatch }
        guard member.deleted == false, member.isBot == false else { throw SlackError.inactiveMember }
        return SlackMember(id: id, label: SlackContent.redacted(member.label ?? id))
    }

    public func invitedChannels(api: SlackAPI = SlackAPI()) async throws -> [SlackInvitedChannel] {
        let channels = try await api.channels(scope: .invitedChannelsOnly, token: token(.bot))
        return channels.compactMap {
            guard !$0.direct, $0.isMpim != true, $0.isMember != false,
                  $0.id.wholeMatch(of: /[CG][A-Z0-9]+/) != nil else { return nil }
            return SlackInvitedChannel(id: $0.id, name: SlackContent.redacted($0.name ?? $0.id))
        }
    }

    public func userGroups(for memberId: String, api: SlackAPI = SlackAPI()) async throws -> [SlackUserGroup] {
        guard SlackSettings.isMemberID(memberId) else { throw SlackError.inactiveMember }
        return try await api.groups(for: memberId, token: token(.bot))
    }
}
