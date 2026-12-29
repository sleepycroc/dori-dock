import DoriDockCore
import SwiftUI

struct SlackDefaultModeBlock: View {
    @Binding var form: ProfileForm
    @Binding var state: SlackDefaultModeEditorState
    let store: SlackModesStore?

    private var slack: SlackSettings {
        form.slack ?? SlackDefaultModeEditorState.coreDefaultSlackSettings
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
        capabilityToggleRow("Your DMs to the app", id: "owner-dm", keyPath: \.ownerCommands.directMessage)
        capabilityToggleRow("Your @app messages in channels", id: "owner-app-mention", keyPath: \.ownerCommands.appMention)
        capabilityToggleRow(
            "Your untagged channel messages",
            id: "owner-untagged",
            keyPath: \.ownerCommands.untaggedChannel,
            note: "Includes replies to teammates; commands sent while the Mac was off follow the catch-up setting."
        )
    }

    @ViewBuilder
    private var appCapabilitiesRows: some View {
        capabilityToggleRow("Post first as the app (only when you ask)", id: "post-first", keyPath: \.postFirst)
        capabilityToggleRow("Edit the app's own messages", id: "edit-own", keyPath: \.editOwnMessages)
        capabilityToggleRow("Eyes reaction when a message is received", id: "receipt", keyPath: \.receipt)
        capabilityToggleRow(
            "Change settings and modes from Slack (you only, after a one-line confirmation)",
            id: "settings-from-slack",
            keyPath: \.settingsFromSlack
        )
    }

    @ViewBuilder
    private var requestsRows: some View {
        VStack(alignment: .leading, spacing: 3) {
            Picker("Requests from others (people and bots)", selection: defaultActionBinding) {
                ForEach(SlackRequestPolicy.Action.allCases, id: \.self) { action in
                    Text(SlackDefaultModeEditorState.actionLabel(action)).tag(action)
                }
            }
            defaultCaption(SlackDefaultModeEditorState.defaultRequestActionStatusText(in: slack))
        }
        SlackRequestOverridesView(form: $form, state: $state, store: store)
    }

    @ViewBuilder
    private var accessAndSharingRows: some View {
        VStack(alignment: .leading, spacing: 3) {
            Picker("Who is received", selection: audienceChoiceBinding) {
                ForEach(SlackAudienceChoice.allCases, id: \.self) { choice in
                    Text(SlackDefaultModeEditorState.audienceLabel(choice)).tag(choice)
                }
            }
            defaultCaption(SlackDefaultModeEditorState.audienceStatusText(in: slack))
        }
        if case .selectedPeople = slack.whoCanAsk {
            TextField("Member IDs", text: selectedMembersBinding, prompt: Text("U012ABCDEF, W034GHIJKL"))
            caption("Comma- or space-separated Slack member IDs starting with U or W.")
        }

        VStack(alignment: .leading, spacing: 3) {
            Picker("What Dori can read", selection: readScopeBinding) {
                ForEach(SlackReadScope.allCases, id: \.self) { scope in
                    Text(SlackDefaultModeEditorState.readScopeLabel(scope)).tag(scope)
                }
            }
            defaultCaption(SlackDefaultModeEditorState.readScopeStatusText(in: slack))
        }

        VStack(alignment: .leading, spacing: 3) {
            Toggle("Send as the owner", isOn: sendAsOwnerBinding)
                .accessibilityIdentifier("default-mode-send-as-owner")
            defaultCaption(SlackDefaultModeEditorState.sendAsOwnerStatusText(in: slack))
            caption("Used only when you say so in dori-dock. Requires an optional user token (xoxp-) and reinstalling the app if user scopes change.")
                .textSelection(.enabled)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text("What others can see").textSelection(.enabled)
            sharingToggleRow("Work in progress", id: "sharing-work", keyPath: \.workInProgress)
            sharingToggleRow("Pull requests", id: "sharing-prs", keyPath: \.pullRequests)
            sharingToggleRow("Deploy status", id: "sharing-deploy", keyPath: \.deployStatus)
            sharingToggleRow("Next steps", id: "sharing-next", keyPath: \.nextSteps)
            sharingToggleRow("Conversation text", id: "sharing-conversation", keyPath: \.conversationText)
            sharingToggleRow("Customer data", id: "sharing-customer", keyPath: \.customerData)
            caption("Secrets are never shared.").textSelection(.enabled)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func capabilityToggleRow(
        _ title: String,
        id: String,
        keyPath: WritableKeyPath<SlackCapabilities, Bool>,
        note: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: capabilityBinding(keyPath))
                .accessibilityIdentifier("default-mode-\(id)")
            defaultCaption(SlackDefaultModeEditorState.capabilityStatusText(keyPath, in: slack))
            if let note {
                caption(note)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func sharingToggleRow(
        _ title: String,
        id: String,
        keyPath: WritableKeyPath<SlackSharing, Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(title, isOn: sharingBinding(keyPath))
                .accessibilityIdentifier("default-mode-\(id)")
            defaultCaption(SlackDefaultModeEditorState.sharingStatusText(keyPath, in: slack))
        }
    }

    private func capabilityBinding(_ keyPath: WritableKeyPath<SlackCapabilities, Bool>) -> Binding<Bool> {
        Binding(
            get: { slack.capabilities[keyPath: keyPath] },
            set: { _ = state.setCapability(keyPath, to: $0, in: &form, store: store) }
        )
    }

    private var defaultActionBinding: Binding<SlackRequestPolicy.Action> {
        Binding(
            get: { slack.capabilities.requests.defaultAction },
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
            get: { slack.readScope },
            set: { _ = state.setReadScope($0, in: &form, store: store) }
        )
    }

    private var sendAsOwnerBinding: Binding<Bool> {
        Binding(
            get: { slack.sendAsOwner },
            set: { _ = state.setSendAsOwner($0, in: &form, store: store) }
        )
    }

    private func sharingBinding(_ keyPath: WritableKeyPath<SlackSharing, Bool>) -> Binding<Bool> {
        Binding(
            get: { slack.sharing[keyPath: keyPath] },
            set: { _ = state.setSharing(keyPath, to: $0, in: &form, store: store) }
        )
    }

    private func defaultCaption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func inlineError(_ text: String) -> some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}
