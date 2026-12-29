import DoriDockCore
import SwiftUI

struct SlackModesSection: View {
    @Binding var form: ProfileForm
    @Binding var state: SlackModesEditorState
    @Binding var defaultModeState: SlackDefaultModeEditorState
    @Binding var ownerMentionState: SlackOwnerMentionEditorState
    /// nil while the profile is not saved yet.
    let store: SlackModesStore?
    /// A saved profile whose Slack settings are not saved yet has no modes to manage until the profile is saved.
    let requiresProfileSave: Bool
    let panelIO: SlackModesPanelIO
    let presentsModals: Bool

    init(
        form: Binding<ProfileForm>,
        state: Binding<SlackModesEditorState>,
        defaultModeState: Binding<SlackDefaultModeEditorState> = .constant(SlackDefaultModeEditorState()),
        ownerMentionState: Binding<SlackOwnerMentionEditorState>,
        store: SlackModesStore?,
        requiresProfileSave: Bool = false,
        panelIO: SlackModesPanelIO = .live,
        presentsModals: Bool = true
    ) {
        _form = form
        _state = state
        _defaultModeState = defaultModeState
        _ownerMentionState = ownerMentionState
        self.store = store
        self.requiresProfileSave = requiresProfileSave
        self.panelIO = panelIO
        self.presentsModals = presentsModals
    }

    private var modes: [SlackMode] {
        form.slack?.modes ?? [.ownerDefault]
    }

    var body: some View {
        if requiresProfileSave {
            Section("Modes") {
                caption(SlackModesEditorState.slackNotSavedMessage)
                    .textSelection(.enabled)
            }
        } else {
            Section("Default mode") {
                SlackDefaultModeBlock(
                    form: $form,
                    state: $defaultModeState,
                    store: store
                )
            }
            modesSection
        }
    }

    private var modesSection: some View {
        Section("Modes") {
            caption("Plain-language documents describing when a mode applies and what Dori does. Modes never expand receive scope, authorize work, or override safety.")
            ForEach(modes) { mode in
                modeRow(mode)
            }
            toolbarRow
            if !state.bannerMessage.isEmpty {
                    Text(verbatim: state.bannerMessage)
                        .font(.caption)
                        .foregroundStyle(state.bannerIsError ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
            }
        }
        .sheet(isPresented: Binding(
            get: { presentsModals && state.activeDraft != nil },
            set: { if !$0 { state.cancelActiveDraft() } }
        )) {
            if let draftBinding = activeDraftBinding {
                SlackModeEditorSheet(
                    draft: draftBinding,
                    mention: form.slack?.ownerMention ?? SlackOwnerMention(),
                    ownerMentionState: ownerMentionState,
                    onCancel: { state.cancelActiveDraft() },
                    onDone: { _ = state.commitActiveDraft(into: &form, store: store) }
                )
            }
        }
        .alert(
            "Delete mode?",
            isPresented: Binding(
                get: { presentsModals && state.pendingDeleteMode != nil },
                set: { if !$0 { state.pendingDeleteMode = nil } }
            ),
            presenting: state.pendingDeleteMode
        ) { target in
            Button("Delete", role: .destructive) {
                _ = state.confirmDelete(from: &form, store: store)
            }
            Button("Cancel", role: .cancel) {
                state.pendingDeleteMode = nil
            }
        } message: { target in
            Text("Delete \"\(target.name)\" from this profile?")
        }
    }

    private var activeDraftBinding: Binding<SlackModeEditorDraft>? {
        guard state.activeDraft != nil else { return nil }
        return Binding(
            get: { state.activeDraft ?? SlackModeEditorDraft(mode: .ownerDefault, isNew: false) },
            set: { state.activeDraft = $0 }
        )
    }

    @ViewBuilder
    private func modeRow(_ mode: SlackMode) -> some View {
        let badgesText = [
            mode.builtIn ? "Built-in" : nil,
            mode.imported ? "Imported" : nil,
        ].compactMap { $0 }.joined(separator: ", ")
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: mode.name.isEmpty ? "Untitled mode" : mode.name)
                            .font(.subheadline.weight(.medium))
                            .textSelection(.enabled)
                        if mode.builtIn {
                            badge("Built-in")
                        }
                        if mode.imported {
                            badge("Imported", tint: .orange)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(SlackModesEditorState.situationLabel(mode.situation))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        if !mode.channels.isEmpty {
                            Text(verbatim: "· " + mode.channels.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .textSelection(.enabled)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    [
                        mode.name.isEmpty ? "Untitled mode" : mode.name,
                        badgesText.isEmpty ? nil : badgesText,
                        SlackModesEditorState.situationLabel(mode.situation),
                    ]
                    .compactMap { $0 }
                    .joined(separator: ", ")
                )
                Spacer(minLength: 8)
                Button {
                    state.beginEditing(mode)
                } label: {
                    Label("Edit…", systemImage: "pencil")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .help("Edit \(mode.id)")
                .accessibilityIdentifier("edit-\(mode.id)")
                .fixedSize()
                Button {
                    _ = state.exportMode(mode, using: panelIO)
                } label: {
                    Label("Export…", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
                .help("Export \(mode.id)")
                .accessibilityIdentifier("export-\(mode.id)")
                .fixedSize()
                if !mode.builtIn {
                    Button(role: .destructive) {
                        state.requestDelete(mode)
                    } label: {
                        Label("Delete…", systemImage: "trash")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.link)
                    .foregroundStyle(.red)
                    .help("Delete \(mode.id)")
                    .accessibilityIdentifier("delete-\(mode.id)")
                    .fixedSize()
                }
                Toggle("Enabled", isOn: enabledBinding(for: mode.id))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel("Enable \(mode.name)")
            }
            if mode.imported && !mode.enabled {
                Text(SlackModesEditorState.importedConfirmationNote)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 3)
    }

    private var toolbarRow: some View {
        HStack(spacing: 10) {
            Menu("Add mode") {
                ForEach(SlackMode.templates) { template in
                    Button(template.name) {
                        _ = state.addFromTemplate(template, into: &form, store: store)
                    }
                }
                Divider()
                Button("Blank mode…") {
                    state.beginAddingBlank()
                }
            }
            Button {
                _ = state.importMode(using: panelIO, into: &form, store: store)
            } label: {
                Label("Import…", systemImage: "square.and.arrow.down")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.link)
            .help("Import mode")
            .accessibilityIdentifier("import-mode")
            .fixedSize()
            Spacer()
        }
    }

    private func enabledBinding(for id: String) -> Binding<Bool> {
        Binding(
            get: { form.slack?.modes.first(where: { $0.id == id })?.enabled ?? false },
            set: { state.setModeEnabled($0, id: id, in: &form, store: store) }
        )
    }

    private func badge(_ title: String, tint: Color = .secondary) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .textSelection(.enabled)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func inlineError(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}

struct SlackModeEditorSheet: View {
    @Binding var draft: SlackModeEditorDraft
    let mention: SlackOwnerMention
    let ownerMentionState: SlackOwnerMentionEditorState
    let onCancel: () -> Void
    let onDone: () -> Void

    private var isBuiltIn: Bool { draft.mode.builtIn }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(draft.isNew ? "Add mode" : (isBuiltIn ? "Edit built-in mode" : "Edit mode")) {
                    TextField("Name", text: nameBinding, prompt: Text("Mode name"))
                    if let error = draft.nameValidationError {
                        inlineError(error)
                    }
                    if isBuiltIn {
                        LabeledContent("Situation") {
                            Text(SlackModesEditorState.situationLabel(.ownerMention))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("Situation", selection: $draft.mode.situation) {
                            ForEach(SlackMode.Situation.allCases, id: \.self) { situation in
                                Text(SlackModesEditorState.situationLabel(situation)).tag(situation)
                            }
                        }
                    }
                    Toggle("Enabled", isOn: $draft.mode.enabled)
                    if draft.mode.imported && !draft.mode.enabled {
                        Text(SlackModesEditorState.importedConfirmationNote)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("Document") {
                    textArea(
                        title: "When",
                        text: whenBinding,
                        prompt: "Describe when this mode applies"
                    )
                    if let error = draft.whenValidationError {
                        inlineError(error)
                    }
                    textArea(
                        title: isBuiltIn ? "What Dori does (My rules)" : "What Dori does",
                        text: doesBinding,
                        prompt: isBuiltIn
                            ? "Optional custom rules for how Dori handles mentions of you"
                            : "Describe how Dori should respond in this situation"
                    )
                    if let error = draft.doesValidationError {
                        inlineError(error)
                    }
                    caption("Mode rules guide how Dori answers and never override its safety rules.")
                }

                if !isBuiltIn {
                    Section("Channels") {
                        TextField(
                            "Channel filter (optional)",
                            text: $draft.channelsText,
                            prompt: Text("All channels, or C012ABCDEF, G034GHIJKL")
                        )
                        if let error = draft.channelsValidationError {
                            inlineError(error)
                        }
                        if !knownChannelRows.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Invited channels")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                ForEach(knownChannelRows) { row in
                                    Toggle(isOn: channelCheckboxBinding(for: row.id)) {
                                        Text(verbatim: "\(row.label) (\(row.id))")
                                    }
                                    .toggleStyle(.checkbox)
                                }
                            }
                        }
                        caption("Leave empty to apply in all allowed channels, or enter comma-separated Slack channel IDs starting with C or G.")
                    }
                }

                Section("Behavior") {
                    if isBuiltIn {
                        builtInBehaviorControls
                    } else {
                        optionalBehaviorControls
                    }
                }
            }
            .formStyle(.grouped)
            .onChange(of: draft.mode) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.channelsText) { _, _ in draft.errorMessage = "" }
            .onChange(of: draft.channelOverridesText) { _, _ in draft.errorMessage = "" }

            Divider()
            HStack {
                if !draft.errorMessage.isEmpty {
                    Text(verbatim: draft.errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(draft.isNew ? "Add" : "Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 520, height: 580)
    }

    private var knownChannelRows: [SlackChannelRowItem] {
        ownerMentionState.channelRows(for: mention, mode: draft.mode)
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { draft.mode.name },
            set: { value in
                let stripped = value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
                draft.mode.name = stripped.count <= 100 ? stripped : String(stripped.prefix(100))
            }
        )
    }

    private var whenBinding: Binding<String> {
        Binding(
            get: { draft.mode.when },
            set: { draft.mode.when = SlackOwnerMentionEditorState.clampRules($0) }
        )
    }

    private var doesBinding: Binding<String> {
        Binding(
            get: { draft.mode.does },
            set: { draft.mode.does = SlackOwnerMentionEditorState.clampRules($0) }
        )
    }

    @ViewBuilder
    private func textArea(title: String, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                Text("\(text.wrappedValue.count)/\(SlackOwnerMentionEditorState.maxRulesLength)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            TextField(title, text: text, prompt: Text(prompt), axis: .vertical)
                .labelsHidden()
                .lineLimit(3...6)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var builtInBehaviorControls: some View {
        Picker("When someone asks you", selection: builtInBinding(\.replyMode, default: .notifyOnly)) {
            Text("Notify me only").tag(SlackOwnerReplyMode.notifyOnly)
            Text("Answer and notify me").tag(SlackOwnerReplyMode.answerAndNotify)
        }

        let rows = ownerMentionState.channelRows(for: mention, mode: draft.mode)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Per-channel reply overrides")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(rows) { row in
                    HStack(spacing: 8) {
                        Text(verbatim: row.label)
                            .textSelection(.enabled)
                        Spacer(minLength: 8)
                        Picker("Reply", selection: builtInChannelOverrideBinding(for: row.id)) {
                            Text("Default").tag(SlackChannelReplyOverride.default)
                            Text("Notify only").tag(SlackChannelReplyOverride.notifyOnly)
                            Text("Answer and notify").tag(SlackChannelReplyOverride.answerAndNotify)
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }
                }
            }
            .padding(.vertical, 2)
        }

        Picker("Before answering", selection: builtInBinding(\.lookup, default: .lookUp)) {
            Text("Use what Dori already knows").tag(SlackLookupDepth.knownContext)
            Text("Look it up first").tag(SlackLookupDepth.lookUp)
        }

        Picker("Before passing to you", selection: builtInBinding(\.handoff, default: .firstAnalysis)) {
            Text("Pass as is").tag(SlackHandoff.passAsIs)
            Text("Add a first analysis").tag(SlackHandoff.firstAnalysis)
            Text("Prepare a first draft").tag(SlackHandoff.firstDraft)
        }
        if (draft.mode.handoff ?? .firstAnalysis) == .firstDraft {
            Toggle("Start drafts only after my OK", isOn: builtInBinding(\.draftNeedsOwnerOK, default: true))
                .accessibilityLabel("Start drafts only after my OK")
        }
        Toggle("Stay out of threads I already answered", isOn: builtInBinding(\.stayOutWhenOwnerReplied, default: true))
            .accessibilityLabel("Stay out of threads I already answered")
        Toggle(
            "Answer once when the app and I are both mentioned",
            isOn: builtInBinding(\.answerOnceWhenBothMentioned, default: true)
        )
        .accessibilityLabel("Answer once when the app and I are both mentioned")
    }

    @ViewBuilder
    private var optionalBehaviorControls: some View {
        Picker("Reply mode", selection: optionalBinding(\.replyMode)) {
            Text("Not set").tag(SlackOptionalKnobChoice<SlackOwnerReplyMode>.notSet)
            Text("Notify only").tag(SlackOptionalKnobChoice<SlackOwnerReplyMode>.value(.notifyOnly))
            Text("Answer and notify").tag(SlackOptionalKnobChoice<SlackOwnerReplyMode>.value(.answerAndNotify))
        }

        VStack(alignment: .leading, spacing: 4) {
            TextField(
                "Per-channel reply overrides",
                text: $draft.channelOverridesText,
                prompt: Text("Optional, e.g. C012ABCDEF=notify, G034GHIJKL=answer")
            )
            if let error = draft.channelOverridesValidationError {
                inlineError(error)
            }
            caption("Format: CHANNEL_ID=notify or CHANNEL_ID=answer, separated by commas.")
        }

        Picker("Before answering", selection: optionalBinding(\.lookup)) {
            Text("Not set").tag(SlackOptionalKnobChoice<SlackLookupDepth>.notSet)
            Text("Use what Dori already knows").tag(SlackOptionalKnobChoice<SlackLookupDepth>.value(.knownContext))
            Text("Look it up first").tag(SlackOptionalKnobChoice<SlackLookupDepth>.value(.lookUp))
        }

        Picker("Before passing to you", selection: optionalBinding(\.handoff)) {
            Text("Not set").tag(SlackOptionalKnobChoice<SlackHandoff>.notSet)
            Text("Pass as is").tag(SlackOptionalKnobChoice<SlackHandoff>.value(.passAsIs))
            Text("Add a first analysis").tag(SlackOptionalKnobChoice<SlackHandoff>.value(.firstAnalysis))
            Text("Prepare a first draft").tag(SlackOptionalKnobChoice<SlackHandoff>.value(.firstDraft))
        }

        Picker("Start drafts only after owner OK", selection: optionalBinding(\.draftNeedsOwnerOK)) {
            Text("Not set").tag(SlackOptionalKnobChoice<Bool>.notSet)
            Text("Yes").tag(SlackOptionalKnobChoice<Bool>.value(true))
            Text("No").tag(SlackOptionalKnobChoice<Bool>.value(false))
        }

        Picker("Stay out when owner already answered", selection: optionalBinding(\.stayOutWhenOwnerReplied)) {
            Text("Not set").tag(SlackOptionalKnobChoice<Bool>.notSet)
            Text("Yes").tag(SlackOptionalKnobChoice<Bool>.value(true))
            Text("No").tag(SlackOptionalKnobChoice<Bool>.value(false))
        }

        Picker("Answer once when both are mentioned", selection: optionalBinding(\.answerOnceWhenBothMentioned)) {
            Text("Not set").tag(SlackOptionalKnobChoice<Bool>.notSet)
            Text("Yes").tag(SlackOptionalKnobChoice<Bool>.value(true))
            Text("No").tag(SlackOptionalKnobChoice<Bool>.value(false))
        }
    }

    private func builtInBinding<Value>(_ key: WritableKeyPath<SlackMode, Value?>, default fallback: Value) -> Binding<Value> {
        Binding(
            get: { draft.mode[keyPath: key] ?? fallback },
            set: { draft.mode[keyPath: key] = $0 }
        )
    }

    private func builtInChannelOverrideBinding(for channelId: String) -> Binding<SlackChannelReplyOverride> {
        Binding(
            get: { SlackChannelReplyOverride(draft.mode.channelReplyModes?[channelId]) },
            set: { choice in
                var overrides = draft.mode.channelReplyModes ?? [:]
                overrides[channelId] = choice.replyMode
                draft.mode.channelReplyModes = overrides
            }
        )
    }

    private func optionalBinding<Value: Hashable & Sendable>(
        _ key: WritableKeyPath<SlackMode, Value?>
    ) -> Binding<SlackOptionalKnobChoice<Value>> {
        Binding(
            get: { SlackOptionalKnobChoice(draft.mode[keyPath: key]) },
            set: { draft.mode[keyPath: key] = $0.unwrapped }
        )
    }

    private func channelCheckboxBinding(for channelId: String) -> Binding<Bool> {
        Binding(
            get: { SlackModeEditorDraft.parseChannelIDs(draft.channelsText).contains(channelId) },
            set: { selected in
                var ids = SlackModeEditorDraft.parseChannelIDs(draft.channelsText)
                if selected {
                    if !ids.contains(channelId) { ids.append(channelId) }
                } else {
                    ids.removeAll { $0 == channelId }
                }
                draft.channelsText = ids.joined(separator: ", ")
            }
        )
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func inlineError(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
