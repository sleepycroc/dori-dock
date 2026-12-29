import DoriDockCore
import SwiftUI

struct SlackDefaultModeBlock: View {
    @Binding var form: ProfileForm
    @Binding var state: SlackDefaultModeEditorState
    let store: SlackModesStore?

    private var slack: SlackSettings {
        form.slack ?? SlackSettings(appName: "", ownerName: "")
    }

    var body: some View {
        ownerCommandsRows
        appCapabilitiesRows
        requestsRows
        accessAndSharingRows
        if !state.bannerMessage.isEmpty {
            inlineError(state.bannerMessage)
        }
    }

    @ViewBuilder
    private var ownerCommandsRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Owner commands")
                .textSelection(.enabled)
            caption(SlackDefaultModeEditorState.ownerLinkStatusText(slack.ownerMention))
                .textSelection(.enabled)
        }
        Toggle("Your DMs to the app", isOn: capabilityBinding(\.ownerCommands.directMessage, default: true))
        Toggle("Your @app messages in channels", isOn: capabilityBinding(\.ownerCommands.appMention, default: true))
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Your untagged channel messages", isOn: capabilityBinding(\.ownerCommands.untaggedChannel, default: false))
            caption("Includes replies to teammates; commands sent while the Mac was off follow the catch-up setting.")
                .textSelection(.enabled)
        }
    }

    @ViewBuilder
    private var appCapabilitiesRows: some View {
        Toggle("Post first as the app (only when you ask)", isOn: capabilityBinding(\.postFirst, default: true))
        Toggle("Edit the app's own messages", isOn: capabilityBinding(\.editOwnMessages, default: true))
        Toggle("Eyes reaction when a message is received", isOn: capabilityBinding(\.receipt, default: true))
        Toggle(
            "Change settings and modes from Slack (you only, after a one-line confirmation)",
            isOn: capabilityBinding(\.settingsFromSlack, default: true)
        )
    }

    @ViewBuilder
    private var requestsRows: some View {
        Picker("Requests from others (people and bots)", selection: defaultActionBinding) {
            ForEach(SlackRequestPolicy.Action.allCases, id: \.self) { action in
                Text(SlackDefaultModeEditorState.actionLabel(action)).tag(action)
            }
        }
        SlackRequestOverridesView(form: $form, state: $state, store: store)
    }

    @ViewBuilder
    private var accessAndSharingRows: some View {
        Picker("Who is received", selection: audienceChoiceBinding) {
            Text("Everyone (members, guests, Slack Connect, other bots)").tag(SlackAudienceChoice.everyone)
            Text("Workspace members, guests excluded").tag(SlackAudienceChoice.members)
            Text("Members and guests").tag(SlackAudienceChoice.membersAndGuests)
            Text("Selected people").tag(SlackAudienceChoice.selectedPeople)
        }
        if case .selectedPeople = slack.whoCanAsk {
            TextField("Member IDs", text: selectedMembersBinding, prompt: Text("U012ABCDEF, W034GHIJKL"))
            caption("Comma- or space-separated Slack member IDs starting with U or W.")
        }

        Picker("What Dori can read", selection: readScopeBinding) {
            Text("Channels it was invited to and its DMs").tag(SlackReadScope.invitedChannelsAndDirectMessages)
            Text("Invited channels only").tag(SlackReadScope.invitedChannelsOnly)
            Text("Public channels too").tag(SlackReadScope.publicChannels)
        }

        VStack(alignment: .leading, spacing: 4) {
            Toggle("Send as the owner", isOn: sendAsOwnerBinding)
            caption("Used only when you say so in dori-dock. Requires an optional user token (xoxp-) and reinstalling the app if user scopes change.")
                .textSelection(.enabled)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text("What others can see").textSelection(.enabled)
            Toggle("Work in progress", isOn: sharingBinding(\.workInProgress, default: true))
            Toggle("Pull requests", isOn: sharingBinding(\.pullRequests, default: true))
            Toggle("Deploy status", isOn: sharingBinding(\.deployStatus, default: true))
            Toggle("Next steps", isOn: sharingBinding(\.nextSteps, default: true))
            Toggle("Conversation text", isOn: sharingBinding(\.conversationText, default: false))
            Toggle("Customer data", isOn: sharingBinding(\.customerData, default: false))
            caption("Secrets are never shared.").textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    private func capabilityBinding(_ keyPath: WritableKeyPath<SlackCapabilities, Bool>, default fallback: Bool) -> Binding<Bool> {
        Binding(
            get: { form.slack?.capabilities[keyPath: keyPath] ?? fallback },
            set: { _ = state.setCapability(keyPath, to: $0, in: &form, store: store) }
        )
    }

    private var defaultActionBinding: Binding<SlackRequestPolicy.Action> {
        Binding(
            get: { form.slack?.capabilities.requests.defaultAction ?? .todo },
            set: { _ = state.setDefaultRequestAction($0, in: &form, store: store) }
        )
    }

    private var audienceChoiceBinding: Binding<SlackAudienceChoice> {
        Binding(
            get: { SlackProfileEditorState.audienceChoice(for: slack.whoCanAsk) },
            set: { _ = state.setAudienceChoice($0, in: &form, store: store) }
        )
    }

    private var selectedMembersBinding: Binding<String> {
        Binding(
            get: { state.selectedMemberIDsText },
            set: { _ = state.setSelectedMemberIDsText($0, in: &form, store: store) }
        )
    }

    private var readScopeBinding: Binding<SlackReadScope> {
        Binding(
            get: { form.slack?.readScope ?? .invitedChannelsAndDirectMessages },
            set: { _ = state.setReadScope($0, in: &form, store: store) }
        )
    }

    private var sendAsOwnerBinding: Binding<Bool> {
        Binding(
            get: { form.slack?.sendAsOwner ?? false },
            set: { _ = state.setSendAsOwner($0, in: &form, store: store) }
        )
    }

    private func sharingBinding(_ keyPath: WritableKeyPath<SlackSharing, Bool>, default fallback: Bool) -> Binding<Bool> {
        Binding(
            get: { form.slack?.sharing[keyPath: keyPath] ?? fallback },
            set: { _ = state.setSharing(keyPath, to: $0, in: &form, store: store) }
        )
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func inlineError(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}
