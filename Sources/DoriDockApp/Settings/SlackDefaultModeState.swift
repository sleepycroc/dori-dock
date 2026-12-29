import DoriDockCore
import Foundation

extension ProfileForm {
    /// Copies behavior fields managed by Default mode from saved Slack settings into the open form.
    mutating func adoptSavedBehavior(from saved: SlackSettings) {
        slack?.capabilities = saved.capabilities
        slack?.whoCanAsk = saved.whoCanAsk
        slack?.readScope = saved.readScope
        slack?.sendAsOwner = saved.sendAsOwner
        slack?.sharing = saved.sharing
    }
}

struct SlackDefaultModeEditorState: Equatable, Sendable {
    var selectedMemberIDsText = ""
    var personInput = ""
    var personAction: SlackRequestPolicy.Action = .todo
    var personError = ""
    var channelInput = ""
    var channelAction: SlackRequestPolicy.Action = .todo
    var channelError = ""
    var selectedWorkType: SlackWorkType = .code
    var workTypeAction: SlackRequestPolicy.Action = .todo
    var bannerMessage = ""
    var bannerIsError = false

    init(slack: SlackSettings? = nil) {
        if case .selectedPeople(let ids) = slack?.whoCanAsk {
            selectedMemberIDsText = ids.joined(separator: ", ")
        }
    }

    private struct SlackNotSaved: LocalizedError {
        var errorDescription: String? { SlackModesEditorState.slackNotSavedMessage }
    }

    static let coreDefaultCapabilities = SlackCapabilities()
    static let coreDefaultRequestPolicy = SlackRequestPolicy()
    static let coreDefaultSlackSettings = SlackSettings(appName: "", ownerName: "")

    static func toggleLabel(_ value: Bool) -> String {
        value ? "On" : "Off"
    }

    static func audienceLabel(_ choice: SlackAudienceChoice) -> String {
        switch choice {
        case .everyone: "Everyone (members, guests, Slack Connect, other bots)"
        case .members: "Workspace members, guests excluded"
        case .membersAndGuests: "Members and guests"
        case .selectedPeople: "Selected people"
        }
    }

    static func audienceLabel(_ audience: SlackAudience) -> String {
        audienceLabel(SlackProfileEditorState.audienceChoice(for: audience))
    }

    static func readScopeLabel(_ scope: SlackReadScope) -> String {
        switch scope {
        case .invitedChannelsAndDirectMessages: "Channels it was invited to and its DMs"
        case .invitedChannelsOnly: "Invited channels only"
        case .publicChannels: "Public channels too"
        }
    }

    static func defaultStatusText(defaultLabel: String, changed: Bool) -> String {
        changed ? "Default: \(defaultLabel) · Changed from default" : "Default: \(defaultLabel)"
    }

    static func capabilityStatusText(
        _ keyPath: KeyPath<SlackCapabilities, Bool>,
        in slack: SlackSettings
    ) -> String {
        let defaultValue = coreDefaultCapabilities[keyPath: keyPath]
        let currentValue = slack.capabilities[keyPath: keyPath]
        return defaultStatusText(defaultLabel: toggleLabel(defaultValue), changed: currentValue != defaultValue)
    }

    static func defaultRequestActionStatusText(in slack: SlackSettings) -> String {
        let defaultValue = coreDefaultRequestPolicy.defaultAction
        let currentValue = slack.capabilities.requests.defaultAction
        return defaultStatusText(defaultLabel: actionLabel(defaultValue), changed: currentValue != defaultValue)
    }

    static func overridesStatusText<Key: Hashable>(
        current: [Key: SlackRequestPolicy.Action],
        defaultMap: [Key: SlackRequestPolicy.Action]
    ) -> String {
        let defaultLabel = defaultMap.isEmpty ? "No overrides" : "\(defaultMap.count) overrides"
        return defaultStatusText(defaultLabel: defaultLabel, changed: current != defaultMap)
    }

    static func audienceStatusText(in slack: SlackSettings) -> String {
        let defaultValue = coreDefaultSlackSettings.whoCanAsk
        let currentValue = slack.whoCanAsk
        return defaultStatusText(defaultLabel: audienceLabel(defaultValue), changed: currentValue != defaultValue)
    }

    static func readScopeStatusText(in slack: SlackSettings) -> String {
        let defaultValue = coreDefaultSlackSettings.readScope
        let currentValue = slack.readScope
        return defaultStatusText(defaultLabel: readScopeLabel(defaultValue), changed: currentValue != defaultValue)
    }

    static func sendAsOwnerStatusText(in slack: SlackSettings) -> String {
        let defaultValue = coreDefaultSlackSettings.sendAsOwner
        let currentValue = slack.sendAsOwner
        return defaultStatusText(defaultLabel: toggleLabel(defaultValue), changed: currentValue != defaultValue)
    }

    static func sharingStatusText(
        _ keyPath: KeyPath<SlackSharing, Bool>,
        in slack: SlackSettings
    ) -> String {
        let defaultValue = coreDefaultSlackSettings.sharing[keyPath: keyPath]
        let currentValue = slack.sharing[keyPath: keyPath]
        return defaultStatusText(defaultLabel: toggleLabel(defaultValue), changed: currentValue != defaultValue)
    }

    static func actionLabel(_ action: SlackRequestPolicy.Action) -> String {
        switch action {
        case .now: "Do now"
        case .todo: "To-do until my OK"
        case .decline: "Decline"
        }
    }

    static func workTypeLabel(_ workType: SlackWorkType) -> String {
        switch workType {
        case .code: "Code changes"
        case .mergeDeploy: "Merge or deploy"
        case .lane: "Start a lane"
        case .message: "Post a message"
        case .settings: "Change settings"
        case .other: "Other"
        }
    }

    static func workTypeRowLabel(for rawKey: String) -> String {
        SlackWorkType(rawValue: rawKey).map(workTypeLabel) ?? rawKey
    }

    static func ownerLinkStatusText(_ mention: SlackOwnerMention) -> String {
        guard let id = mention.ownerUserId, !id.isEmpty else {
            return "Needs your linked Slack account (Not linked)"
        }
        if let name = mention.ownerUserName, !name.isEmpty, name != id {
            return "Needs your linked Slack account (Linked: \(name), \(id))"
        }
        return "Needs your linked Slack account (Linked: \(id))"
    }

    static func isValidSelectedMembers(_ ids: [String]) -> Bool {
        ids.allSatisfy { $0.wholeMatch(of: /[UW][A-Z0-9]+/) != nil }
    }

    mutating func syncFromSaved(_ saved: SlackSettings) {
        if case .selectedPeople(let ids) = saved.whoCanAsk,
           SlackProfileEditorState.parseMemberIDs(selectedMemberIDsText) != ids {
            selectedMemberIDsText = ids.joined(separator: ", ")
        }
    }

    mutating func clearBanner() {
        bannerMessage = ""
        bannerIsError = false
    }

    private static func errorMessage(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private mutating func perform(
        _ change: (inout SlackSettings) throws -> Void,
        form: inout ProfileForm,
        store: SlackModesStore?
    ) -> Bool {
        guard let store else {
            guard var slack = form.slack else { return false }
            do {
                try change(&slack)
                try slack.capabilities.requests.validate()
                if case .selectedPeople(let ids) = slack.whoCanAsk, !Self.isValidSelectedMembers(ids) {
                    throw SettingsValidationError.invalidSlackMember
                }
                form.slack = slack
                clearBanner()
                return true
            } catch {
                bannerMessage = Self.errorMessage(error)
                bannerIsError = true
                return false
            }
        }
        do {
            let saved = try store.updateProfile(store.profileId) { latest in
                guard var slack = latest.slack else { throw SlackNotSaved() }
                try change(&slack)
                var updated = latest
                updated.slack = slack
                return updated
            }
            if let slack = saved.slack {
                form.adoptSavedModes(from: slack)
                form.adoptSavedBehavior(from: slack)
                syncFromSaved(slack)
            }
            clearBanner()
            return true
        } catch {
            bannerMessage = Self.errorMessage(error)
            bannerIsError = true
            return false
        }
    }

    @discardableResult
    mutating func setCapability(
        _ keyPath: WritableKeyPath<SlackCapabilities, Bool>, to value: Bool,
        in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ $0.capabilities[keyPath: keyPath] = value }, form: &form, store: store)
    }

    @discardableResult
    mutating func setDefaultRequestAction(
        _ action: SlackRequestPolicy.Action, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ $0.capabilities.requests.defaultAction = action }, form: &form, store: store)
    }

    @discardableResult
    mutating func setAudienceChoice(
        _ choice: SlackAudienceChoice, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        let parsed = SlackProfileEditorState.parseMemberIDs(selectedMemberIDsText)
        let target: SlackAudience = switch choice {
        case .everyone: .everyone
        case .members: .members
        case .membersAndGuests: .membersAndGuests
        case .selectedPeople: .selectedPeople(Self.isValidSelectedMembers(parsed) ? parsed : [])
        }
        return perform({ $0.whoCanAsk = target }, form: &form, store: store)
    }

    @discardableResult
    mutating func setSelectedMemberIDsText(
        _ text: String, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        selectedMemberIDsText = text
        let ids = SlackProfileEditorState.parseMemberIDs(text)
        guard Self.isValidSelectedMembers(ids) else {
            bannerMessage = SettingsValidationError.invalidSlackMember.description
            bannerIsError = true
            return false
        }
        return perform({ $0.whoCanAsk = .selectedPeople(ids) }, form: &form, store: store)
    }

    @discardableResult
    mutating func setReadScope(
        _ scope: SlackReadScope, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ $0.readScope = scope }, form: &form, store: store)
    }

    @discardableResult
    mutating func setSendAsOwner(
        _ enabled: Bool, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ $0.sendAsOwner = enabled }, form: &form, store: store)
    }

    @discardableResult
    mutating func setSharing(
        _ keyPath: WritableKeyPath<SlackSharing, Bool>, to value: Bool,
        in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ $0.sharing[keyPath: keyPath] = value }, form: &form, store: store)
    }

    @discardableResult
    mutating func addPersonOverride(in form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        let id = personInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SlackRequestPolicy.isRequesterID(id) else {
            personError = "Enter a Slack member or bot ID starting with U, W, or B."
            return false
        }
        let action = personAction
        guard perform({ $0.capabilities.requests.people[id] = action }, form: &form, store: store) else { return false }
        personInput = ""
        personError = ""
        return true
    }

    @discardableResult
    mutating func setPersonOverrideAction(
        id: String, action: SlackRequestPolicy.Action, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        guard SlackRequestPolicy.isRequesterID(id) else { return false }
        return perform({ $0.capabilities.requests.people[id] = action }, form: &form, store: store)
    }

    @discardableResult
    mutating func removePersonOverride(id: String, in form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        perform({ $0.capabilities.requests.people.removeValue(forKey: id) }, form: &form, store: store)
    }

    @discardableResult
    mutating func addChannelOverride(in form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        let id = channelInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SlackRequestPolicy.isConversationID(id) else {
            channelError = "Enter a Slack channel or conversation ID starting with C, G, or D."
            return false
        }
        let action = channelAction
        guard perform({ $0.capabilities.requests.channels[id] = action }, form: &form, store: store) else { return false }
        channelInput = ""
        channelError = ""
        return true
    }

    @discardableResult
    mutating func setChannelOverrideAction(
        id: String, action: SlackRequestPolicy.Action, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        guard SlackRequestPolicy.isConversationID(id) else { return false }
        return perform({ $0.capabilities.requests.channels[id] = action }, form: &form, store: store)
    }

    @discardableResult
    mutating func removeChannelOverride(id: String, in form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        perform({ $0.capabilities.requests.channels.removeValue(forKey: id) }, form: &form, store: store)
    }

    @discardableResult
    mutating func addWorkTypeOverride(in form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        let key = selectedWorkType.rawValue, action = workTypeAction
        return perform({ $0.capabilities.requests.workTypes[key] = action }, form: &form, store: store)
    }

    @discardableResult
    mutating func setWorkTypeOverrideAction(
        key: String, action: SlackRequestPolicy.Action, in form: inout ProfileForm, store: SlackModesStore?
    ) -> Bool {
        perform({ $0.capabilities.requests.workTypes[key] = action }, form: &form, store: store)
    }

    @discardableResult
    mutating func removeWorkTypeOverride(key: String, in form: inout ProfileForm, store: SlackModesStore?) -> Bool {
        perform({ $0.capabilities.requests.workTypes.removeValue(forKey: key) }, form: &form, store: store)
    }
}
