import DoriDockCore
import SwiftUI

struct SlackProfileSection: View {
    @Environment(AppModel.self) private var model
    @Binding var form: ProfileForm
    @Binding var baselineOwnerMention: SlackOwnerMention
    let originalProfile: DoriProfile?
    let paths: DockPaths
    let modesPanelIO: SlackModesPanelIO
    @State private var state: SlackProfileEditorState
    @State private var checkTask: Task<Void, Never>?

    init(
        form: Binding<ProfileForm>,
        baselineOwnerMention: Binding<SlackOwnerMention>,
        originalProfile: DoriProfile?,
        paths: DockPaths = DockPaths(),
        modesPanelIO: SlackModesPanelIO = .live
    ) {
        _form = form
        _baselineOwnerMention = baselineOwnerMention
        self.originalProfile = originalProfile
        self.paths = paths
        self.modesPanelIO = modesPanelIO
        _state = State(initialValue: SlackProfileEditorState(
            slack: form.wrappedValue.slack,
            savedProfileId: originalProfile?.id
        ))
    }

    private var editing: Bool { originalProfile != nil }
    private var liveSavedProfile: DoriProfile? {
        guard let id = originalProfile?.id else { return nil }
        return model.profiles.first(where: { $0.id == id }) ?? originalProfile
    }

    var body: some View {
        Section("Slack") {
            Toggle("Attach Slack app", isOn: attachedBinding)
            if form.slack != nil {
                attachedContent
            } else {
                caption("Attach one Slack app to let teammates ask questions and hand to-dos to this Dori.")
            }
        }
        .onAppear {
            if form.slack != nil {
                state.refreshTokens(paths: paths)
                syncExternalOwnerMention()
            }
        }
        .onChange(of: model.profiles) {
            syncExternalOwnerMention()
        }
        .onDisappear {
            checkTask?.cancel()
            state.cancelConnectionCheck()
        }
        if form.slack != nil {
            SlackOwnerMentionSection(
                form: $form,
                state: $state.ownerMention,
                savedProfileId: state.savedProfileId,
                savedProfile: liveSavedProfile,
                paths: paths
            )
            SlackModesSection(
                form: $form,
                state: $state.modes,
                ownerMentionState: $state.ownerMention,
                store: modesStore,
                requiresProfileSave: editing && liveSavedProfile?.slack == nil,
                panelIO: modesPanelIO
            )
        }
    }

    /// Modes write straight to a profile whose Slack settings are saved; otherwise they save with the profile.
    private var modesStore: SlackModesStore? {
        guard let id = originalProfile?.id, liveSavedProfile?.slack != nil else { return nil }
        return SlackModesStore(profileId: id, settingsStore: model.settingsStore)
    }

    private func syncExternalOwnerMention() {
        guard editing, let id = originalProfile?.id else { return }
        let latest = (try? model.settingsStore.load().profiles.first(where: { $0.id == id })) ?? liveSavedProfile
        if state.ownerMention.reconcileExternalOwnerMention(saved: latest, into: &form) {
            baselineOwnerMention = state.ownerMention.baselineOwnerMention
        }
    }

    private var attachedBinding: Binding<Bool> {
        Binding(
            get: { form.slack != nil },
            set: { attach in
                if attach {
                    form.attachSlack()
                    state.refreshTokens(paths: paths)
                } else {
                    checkTask?.cancel()
                    state.cancelConnectionCheck()
                    form.slack = nil
                    state.connectionResult = ""
                    state.connectionIsError = false
                    state.manifestStatus = ""
                    state.manifestIsError = false
                }
            }
        )
    }

    @ViewBuilder
    private var attachedContent: some View {
        Toggle("Enable Slack listener", isOn: slackBinding(\.enabled, default: true))
        TextField("App name", text: slackBinding(\.appName, default: ""), prompt: Text("Godori"))
        TextField("Owner name", text: slackBinding(\.ownerName, default: ""), prompt: Text("How Dori refers to you"))

        manifestAndSetup
        tokensGroup
        connectionGroup
        optionsGroup
    }

    @ViewBuilder
    private var manifestAndSetup: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Copy app manifest") {
                    guard let slack = form.slack else { return }
                    state.copyManifest(for: slack)
                }
                if !state.manifestStatus.isEmpty {
                    Text(state.manifestStatus)
                        .font(.caption)
                        .foregroundStyle(state.manifestIsError ? .red : .secondary)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Create a Slack app from the copied manifest at api.slack.com/apps, and generate an app-level token with connections:write.")
                Text("2. Have a workspace admin install the app to the workspace.")
                Text("3. Paste the tokens below and click Save for each token.")
                Text("4. Click Check connection, save the profile, and invite the app to channels.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var tokensGroup: some View {
        if state.savedProfileId == nil {
            caption(SlackTokenDraft.saveProfileFirst)
        }
        tokenEditor(\.botToken)
        tokenEditor(\.appToken)
        tokenEditor(\.userToken, note: "Only needed for Send as the owner.")
    }

    private func tokenEditor(_ token: WritableKeyPath<SlackProfileEditorState, SlackTokenDraft>, note: String? = nil) -> some View {
        let draft = $state[dynamicMember: token]
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                SecureField(draft.wrappedValue.title, text: draft.input, prompt: Text(draft.wrappedValue.placeholder))
                    .disabled(state.savedProfileId == nil)
                Button("Save") {
                    if state.saveToken(token, paths: paths) {
                        model.reloadSettings()
                    }
                }
                .disabled(
                    draft.wrappedValue.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        || state.savedProfileId == nil
                )
            }
            HStack(spacing: 8) {
                if let stored = draft.wrappedValue.stored {
                    Text(stored ? "Stored" : "Not stored")
                        .font(.caption)
                        .foregroundStyle(stored ? .primary : .secondary)
                }
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if draft.wrappedValue.stored == true {
                    Button("Remove", role: .destructive) {
                        if state.removeToken(token, paths: paths) {
                            model.reloadSettings()
                        }
                    }
                    .controlSize(.small)
                }
            }
            if !draft.wrappedValue.message.isEmpty {
                Text(draft.wrappedValue.message)
                    .font(.caption)
                    .foregroundStyle(draft.wrappedValue.isError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var connectionGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button("Check connection") { checkConnection() }
                    .disabled(state.checkingConnection || state.savedProfileId == nil)
                if state.checkingConnection {
                    ProgressView().controlSize(.small)
                }
                if editing, let live = model.slackStatus[form.id] {
                    Spacer()
                    liveStatusLabel(live)
                }
            }
            if let slack = form.slack,
               slack.teamId != nil || slack.appId != nil || slack.botUserId != nil {
                Text(boundSummary(slack))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if !state.connectionResult.isEmpty {
                Text(state.connectionResult)
                    .font(.caption)
                    .foregroundStyle(state.connectionIsError ? .red : .primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
    }

    private func boundSummary(_ slack: SlackSettings) -> String {
        let workspace = slack.teamName ?? slack.teamId ?? "unknown"
        let app = slack.appId ?? "unverified"
        let bot = slack.botUserId ?? "unverified"
        return "Bound workspace: \(workspace) · App ID: \(app) · Bot ID: \(bot)"
    }

    @ViewBuilder
    private func liveStatusLabel(_ status: SlackStatus) -> some View {
        switch status {
        case .connected:
            Text("Connected").font(.caption).foregroundStyle(.green)
        case .connecting:
            Text("Connecting…").font(.caption).foregroundStyle(.secondary)
        case .error(let reason):
            Text(reason).font(.caption).foregroundStyle(.red).lineLimit(1)
        }
    }

    @ViewBuilder
    private var optionsGroup: some View {
        Picker("Who can ask", selection: audienceChoiceBinding) {
            Text("Workspace members, guests excluded").tag(SlackAudienceChoice.members)
            Text("Members and guests").tag(SlackAudienceChoice.membersAndGuests)
            Text("Selected people").tag(SlackAudienceChoice.selectedPeople)
        }
        if case .selectedPeople = form.slack?.whoCanAsk {
            TextField(
                "Member IDs",
                text: selectedMembersBinding,
                prompt: Text("U012ABCDEF, W034GHIJKL")
            )
            caption("Comma- or space-separated Slack member IDs starting with U or W.")
        }

        Picker("Work requests from others", selection: slackBinding(\.allowWorkRequests, default: true)) {
            Text("Allowed: passed to you as to-dos").tag(true)
            Text("Not allowed").tag(false)
        }

        VStack(alignment: .leading, spacing: 6) {
            Text("What others can see")
            Toggle("Work in progress", isOn: slackBinding(\.sharing.workInProgress, default: true))
            Toggle("Pull requests", isOn: slackBinding(\.sharing.pullRequests, default: true))
            Toggle("Deploy status", isOn: slackBinding(\.sharing.deployStatus, default: true))
            Toggle("Next steps", isOn: slackBinding(\.sharing.nextSteps, default: true))
            Toggle("Conversation text", isOn: slackBinding(\.sharing.conversationText, default: false))
            Toggle("Customer data", isOn: slackBinding(\.sharing.customerData, default: false))
            caption("Secrets are never shared.")
        }
        .padding(.vertical, 2)

        Picker("What Dori can read", selection: slackBinding(\.readScope, default: .invitedChannelsAndDirectMessages)) {
            Text("Channels it was invited to and its DMs").tag(SlackReadScope.invitedChannelsAndDirectMessages)
            Text("Invited channels only").tag(SlackReadScope.invitedChannelsOnly)
        }

        VStack(alignment: .leading, spacing: 4) {
            Toggle("Send as the owner", isOn: slackBinding(\.sendAsOwner, default: false))
            caption("Used only when you say so in dori-dock. Requires an optional user token (xoxp-) and reinstalling the app if user scopes change.")
        }

        Picker("Questions while the Mac is off", selection: slackBinding(\.catchUpWhenOffline, default: true)) {
            Text("Answer them when back").tag(true)
            Text("Ignore").tag(false)
        }
    }

    private var audienceChoiceBinding: Binding<SlackAudienceChoice> {
        Binding(
            get: {
                guard let slack = form.slack else { return .members }
                return SlackProfileEditorState.audienceChoice(for: slack.whoCanAsk)
            },
            set: { choice in
                form.slack?.whoCanAsk = state.audience(for: choice)
            }
        )
    }

    private var selectedMembersBinding: Binding<String> {
        Binding(
            get: { state.selectedMemberIDsText },
            set: { text in
                state.selectedMemberIDsText = text
                form.slack?.whoCanAsk = .selectedPeople(SlackProfileEditorState.parseMemberIDs(text))
            }
        )
    }

    private func slackBinding<Value>(_ keyPath: WritableKeyPath<SlackSettings, Value>, default fallback: Value) -> Binding<Value> {
        Binding(
            get: { form.slack?[keyPath: keyPath] ?? fallback },
            set: { newValue in form.slack?[keyPath: keyPath] = newValue }
        )
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func checkConnection() {
        checkTask?.cancel()
        let draftProfile = form.profile
        let paths = paths
        let generation = state.beginConnectionCheck()
        checkTask = Task {
            let outcome: Result<(summary: String, verified: DoriProfile?), Error>
            do {
                let value = try await SlackProfileEditorState.performConnectionCheck(
                    draftProfile: draftProfile,
                    paths: paths
                )
                outcome = .success(value)
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled else { return }
            _ = state.finishConnectionCheck(generation: generation, result: outcome, form: &form)
        }
    }
}
