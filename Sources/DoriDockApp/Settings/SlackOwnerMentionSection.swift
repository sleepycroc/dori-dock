import DoriDockCore
import SwiftUI

struct SlackOwnerMentionSection: View {
    @Binding var form: ProfileForm
    @Binding var state: SlackOwnerMentionEditorState
    let savedProfileId: String?
    let savedProfile: DoriProfile?
    let paths: DockPaths

    @State private var memberLookupTask: Task<Void, Never>?
    @State private var channelsLoadTask: Task<Void, Never>?
    @State private var groupsLoadTask: Task<Void, Never>?

    private var mention: SlackOwnerMention {
        form.slack?.ownerMention ?? SlackOwnerMention()
    }

    private var mode: SlackMode { form.slack?.ownerMode ?? .ownerDefault }

    private var isLinked: Bool {
        state.isLinked(mention)
    }

    private var hasSavedCheckedConnection: Bool {
        guard savedProfileId != nil,
              let slack = savedProfile?.slack,
              let teamId = slack.teamId, !teamId.isEmpty,
              let botUserId = slack.botUserId, !botUserId.isEmpty else {
            return false
        }
        return true
    }

    private var directoryPrerequisiteMessage: String? {
        if savedProfileId == nil || savedProfile?.slack == nil {
            return SlackOwnerMentionEditorState.saveProfileFirstMessage
        }
        if !hasSavedCheckedConnection {
            return SlackOwnerMentionEditorState.checkConnectionFirstMessage
        }
        return nil
    }

    var body: some View {
        Section("Owner mentions") {
            accountGroup
            enableGroup
            channelsGroup
            mentionsGroup
            behaviorGroup
            rulesGroup
        }
        .onDisappear {
            memberLookupTask?.cancel()
            channelsLoadTask?.cancel()
            groupsLoadTask?.cancel()
            state.cancelTasks()
        }
    }

    @ViewBuilder
    private var accountGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Your Slack account")
            HStack {
                TextField("Member ID", text: memberIDBinding, prompt: Text("U012ABCDEF"))
                Button("Find") { findMember() }
                    .disabled(
                        state.lookingUpMember
                            || !hasSavedCheckedConnection
                            || state.memberIDInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                if state.lookingUpMember {
                    ProgressView().controlSize(.small)
                }
                if state.canLink(mention) {
                    Button("Link") {
                        let previousOwnerID = mention.ownerUserId
                        if state.linkFoundMember(into: &form),
                           form.slack?.ownerMention.ownerUserId != previousOwnerID {
                            groupsLoadTask?.cancel()
                        }
                    }
                }
                if isLinked {
                    Button("Unlink", role: .destructive) {
                        memberLookupTask?.cancel()
                        groupsLoadTask?.cancel()
                        state.unlink(from: &form)
                    }
                }
            }
            if let summary = state.linkedSummary(mention) {
                Text(verbatim: summary)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
            if !state.memberLookupMessage.isEmpty {
                Text(verbatim: state.memberLookupMessage)
                    .font(.caption)
                    .foregroundStyle(state.memberLookupIsError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else if let prerequisite = directoryPrerequisiteMessage {
                caption(prerequisite)
            }
            caption("In Slack, open your profile, click the More (⋯) menu, and choose Copy member ID.")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var enableGroup: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(
                "Treat mentions of me as messages to me",
                isOn: mentionBinding(\.enabled, default: false)
            )
            .disabled(!isLinked)
            caption("Turning this on requires applying the updated app manifest (Copy app manifest above) to your Slack app and reinstalling it.")
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var channelsGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Channels", selection: channelFilterBinding) {
                Text("All channels the app is in").tag(SlackChannelFilterChoice.allInvited)
                Text("Selected channels").tag(SlackChannelFilterChoice.selected)
            }
            HStack {
                Button("Load channels") { loadChannels() }
                    .disabled(state.loadingChannels || !hasSavedCheckedConnection)
                if state.loadingChannels {
                    ProgressView().controlSize(.small)
                }
            }
            if !state.channelsMessage.isEmpty {
                Text(verbatim: state.channelsMessage)
                    .font(.caption)
                    .foregroundStyle(state.channelsIsError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let rows = state.channelRows(for: mention, mode: mode)
            if !rows.isEmpty {
                let isSelectedMode = SlackOwnerMentionEditorState.channelFilterChoice(for: mention.channels) == .selected
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            if isSelectedMode {
                                Toggle(isOn: channelSelectionBinding(for: row.id)) {
                                    Text(verbatim: row.label)
                                }
                                .toggleStyle(.checkbox)
                            } else {
                                Text(verbatim: row.label)
                            }
                            Spacer(minLength: 8)
                            Picker("Reply", selection: channelOverrideBinding(for: row.id)) {
                                Text("Default").tag(SlackChannelReplyOverride.default)
                                Text("Notify only").tag(SlackChannelReplyOverride.notifyOnly)
                                Text("Answer and notify").tag(SlackChannelReplyOverride.answerAndNotify)
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var mentionsGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Mentions")
            caption("Personal mentions of your linked Slack account are always included when enabled.")
            Toggle("@here", isOn: mentionBinding(\.groups.here, default: false))
            Toggle("@channel and @everyone", isOn: mentionBinding(\.groups.channel, default: false))
            HStack {
                Button("Load my groups") { loadUserGroups() }
                    .disabled(state.loadingGroups || !isLinked || !hasSavedCheckedConnection)
                if state.loadingGroups {
                    ProgressView().controlSize(.small)
                }
            }
            if !state.groupsMessage.isEmpty {
                Text(verbatim: state.groupsMessage)
                    .font(.caption)
                    .foregroundStyle(state.groupsIsError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            let rows = state.groupRows(for: mention)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(rows) { row in
                        Toggle(isOn: groupSelectionBinding(for: row.id)) {
                            Text(verbatim: row.label)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var behaviorGroup: some View {
        Picker("When someone asks you", selection: modeBinding(\.replyMode, default: .notifyOnly)) {
            Text("Notify me only").tag(SlackOwnerReplyMode.notifyOnly)
            Text("Answer and notify me").tag(SlackOwnerReplyMode.answerAndNotify)
        }

        Picker("Before answering", selection: modeBinding(\.lookup, default: .lookUp)) {
            Text("Use what Dori already knows").tag(SlackLookupDepth.knownContext)
            Text("Look it up first").tag(SlackLookupDepth.lookUp)
        }

        Picker("Before passing to you", selection: modeBinding(\.handoff, default: .firstAnalysis)) {
            Text("Pass as is").tag(SlackHandoff.passAsIs)
            Text("Add a first analysis").tag(SlackHandoff.firstAnalysis)
            Text("Prepare a first draft").tag(SlackHandoff.firstDraft)
        }
        if mode.handoff == .firstDraft {
            Toggle(
                "Start drafts only after my OK",
                isOn: modeBinding(\.draftNeedsOwnerOK, default: true)
            )
        }

        Toggle(
            "Stay out of threads I already answered",
            isOn: modeBinding(\.stayOutWhenOwnerReplied, default: true)
        )
        Toggle(
            "Answer once when the app and I are both mentioned",
            isOn: modeBinding(\.answerOnceWhenBothMentioned, default: true)
        )
    }

    @ViewBuilder
    private var rulesGroup: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("My rules")
                Spacer()
                Text("\(mode.does.count)/\(SlackOwnerMentionEditorState.maxRulesLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            TextField(
                "My rules",
                text: rulesBinding,
                prompt: Text("Optional custom rules for how Dori handles mentions of you"),
                axis: .vertical
            )
            .labelsHidden()
            .lineLimit(3...6)
            caption("Your rules change how Dori answers but can never override its safety rules.")
        }
        .padding(.vertical, 2)
    }

    private var memberIDBinding: Binding<String> {
        Binding(
            get: { state.memberIDInput },
            set: { newValue in
                let previous = state.memberIDInput.trimmingCharacters(in: .whitespacesAndNewlines)
                let next = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if next != previous {
                    memberLookupTask?.cancel()
                }
                state.updateMemberIDInput(newValue)
            }
        )
    }

    private var channelFilterBinding: Binding<SlackChannelFilterChoice> {
        Binding(
            get: { SlackOwnerMentionEditorState.channelFilterChoice(for: mention.channels) },
            set: { state.setChannelFilterChoice($0, into: &form) }
        )
    }

    private func channelSelectionBinding(for channelId: String) -> Binding<Bool> {
        Binding(
            get: { state.isChannelSelected(channelId, in: mention) },
            set: { state.setChannelSelected($0, channelId: channelId, into: &form) }
        )
    }

    private func channelOverrideBinding(for channelId: String) -> Binding<SlackChannelReplyOverride> {
        Binding(
            get: { state.channelReplyOverride(for: channelId, in: mode) },
            set: { state.setChannelReplyOverride($0, channelId: channelId, into: &form) }
        )
    }

    private func groupSelectionBinding(for groupId: String) -> Binding<Bool> {
        Binding(
            get: { state.isGroupSelected(groupId, in: mention) },
            set: { state.setGroupSelected($0, groupId: groupId, into: &form) }
        )
    }

    private var rulesBinding: Binding<String> {
        Binding(
            get: { mode.does },
            set: { form.slack?.ownerMode.does = SlackOwnerMentionEditorState.clampRules($0) }
        )
    }

    private func modeBinding<Value>(_ key: WritableKeyPath<SlackMode, Value?>, default fallback: Value) -> Binding<Value> {
        Binding(get: { mode[keyPath: key] ?? fallback }, set: { form.slack?.ownerMode[keyPath: key] = $0 })
    }

    private func mentionBinding<Value>(
        _ keyPath: WritableKeyPath<SlackOwnerMention, Value>,
        default fallback: Value
    ) -> Binding<Value> {
        Binding(
            get: { form.slack?.ownerMention[keyPath: keyPath] ?? fallback },
            set: { newValue in form.slack?.ownerMention[keyPath: keyPath] = newValue }
        )
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func findMember() {
        memberLookupTask?.cancel()
        let memberID = state.memberIDInput
        let savedId = savedProfileId
        let paths = paths
        let generation = state.beginMemberLookup()
        memberLookupTask = Task {
            let outcome: Result<SlackMember, Error>
            do {
                outcome = .success(try await SlackOwnerMentionEditorState.performMemberLookup(
                    memberID: memberID,
                    savedProfileId: savedId,
                    paths: paths
                ))
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled else { return }
            _ = state.finishMemberLookup(generation: generation, result: outcome)
        }
    }

    private func loadChannels() {
        channelsLoadTask?.cancel()
        let savedId = savedProfileId
        let paths = paths
        let generation = state.beginChannelsLoad()
        channelsLoadTask = Task {
            let outcome: Result<[SlackInvitedChannel], Error>
            do {
                outcome = .success(try await SlackOwnerMentionEditorState.performLoadChannels(
                    savedProfileId: savedId,
                    paths: paths
                ))
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled else { return }
            _ = state.finishChannelsLoad(generation: generation, result: outcome)
        }
    }

    private func loadUserGroups() {
        groupsLoadTask?.cancel()
        let linkedID = mention.ownerUserId
        let savedId = savedProfileId
        let paths = paths
        let generation = state.beginGroupsLoad()
        groupsLoadTask = Task {
            let outcome: Result<[SlackUserGroup], Error>
            do {
                outcome = .success(try await SlackOwnerMentionEditorState.performLoadUserGroups(
                    linkedMemberID: linkedID,
                    savedProfileId: savedId,
                    paths: paths
                ))
            } catch {
                outcome = .failure(error)
            }
            guard !Task.isCancelled else { return }
            _ = state.finishGroupsLoad(generation: generation, result: outcome)
        }
    }
}
