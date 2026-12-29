import AppKit
import DoriDockCore
import SwiftUI

struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var form: ProfileForm
    @State private var baselineOwnerMention: SlackOwnerMention
    @State private var rulesState = RulesEditorState()
    @State private var viewsState = ViewsEditorState()
    @State private var statusesState = StatusesEditorState()
    @State private var githubConnection: GitHubConnectionModel?
    @State private var invalidField: ProfileForm.Field?
    @State private var message = ""
    private let originalProfile: DoriProfile?
    private var editing: Bool { originalProfile != nil }

    init(profile: DoriProfile?) {
        originalProfile = profile
        _form = State(initialValue: ProfileForm(profile))
        _baselineOwnerMention = State(initialValue: profile?.slack?.ownerMention ?? SlackOwnerMention())
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(editing ? "Edit profile" : "Add profile") {
                    TextField("Profile ID", text: $form.id, prompt: Text("my-dori"))
                        .disabled(editing)
                    feedback(.id)
                    TextField("Name", text: $form.name)
                    feedback(.name)
                }
                paths
                Section("Lead") {
                    Picker("Runtime", selection: $form.runtime) {
                        ForEach(SessionRuntime.allCases, id: \.self) { runtime in
                            Text(runtime.rawValue).tag(runtime)
                        }
                    }
                    TextField("Lead session ID", text: $form.leadSession, prompt: Text("Optional"))
                    delivery
                }
                SlackProfileSection(
                    form: $form,
                    baselineOwnerMention: $baselineOwnerMention,
                    originalProfile: originalProfile,
                    paths: model.paths
                )
                if let blocksStore {
                    RulesSection(
                        form: $form,
                        baselineOwnerMention: $baselineOwnerMention,
                        state: $rulesState,
                        savedProfile: liveSavedProfile,
                        store: blocksStore
                    )
                    ViewsSection(
                        form: $form,
                        baselineOwnerMention: $baselineOwnerMention,
                        state: $viewsState,
                        savedProfile: liveSavedProfile,
                        store: blocksStore
                    )
                    StatusesSection(
                        form: $form,
                        baselineOwnerMention: $baselineOwnerMention,
                        state: $statusesState,
                        savedProfile: liveSavedProfile,
                        store: blocksStore
                    )
                    if let githubConnection {
                        GitHubSection(connection: githubConnection)
                    }
                    PendingDraftsSection(drafts: (liveSavedProfile?.blocks ?? form.blocks)?.pending ?? [])
                } else {
                    Section("Rules, views, statuses, and GitHub") {
                        deliveryCaption(BlocksProfileStore.saveProfileFirstMessage)
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear { makeGitHubConnection() }
            .onChange(of: form) { message = "" }
            .onChange(of: model.profiles) { syncSavedBlocks() }
            Divider()
            HStack {
                feedback(nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 540, height: 620)
    }

    @ViewBuilder
    private var delivery: some View {
        Picker("Delivery", selection: $form.delivery) {
            Text("Inbound file the lead watches").tag(ProfileForm.DeliveryChoice.inboundFile)
            Text("omo thread send").tag(ProfileForm.DeliveryChoice.omoThread)
        }
        switch form.delivery {
        case .inboundFile:
            deliveryCaption("Works with any agent harness that can monitor a command.")
        case .omoThread:
            omoThreadRow
            feedback(.omoThread)
            TextField("omo environment", text: $form.omoEnvironment, prompt: Text("Optional, e.g. OMO_GPT_ACCOUNT=personal"))
            feedback(.omoEnvironment)
            deliveryCaption("Variables for the omo command, for a lead on another omo account.")
        }
    }

    private var omoThreadRow: some View {
        HStack {
            TextField("omo thread", text: $form.omoThread, prompt: Text("Thread value from omo thread list"))
            OmoThreadPicker(selection: $form.omoThread, environment: form.parsedEnvironment)
        }
    }

    private func deliveryCaption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var paths: some View {
        Section("Locations") {
            pathRow("Working folder", path: $form.workingDirectory, directory: true)
            feedback(.workingDirectory)
            pathRow("Config file", path: $form.configPath, directory: false)
            feedback(.configPath)
            TextField("State directory override", text: $form.stateDirOverride, prompt: Text("Optional"))
            feedback(.stateDirOverride)
        }
    }

    private func pathRow(_ title: String, path: Binding<String>, directory: Bool) -> some View {
        HStack {
            TextField(title, text: path)
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = directory
                panel.canChooseFiles = !directory
                panel.showsHiddenFiles = true
                if panel.runModal() == .OK, let url = panel.url {
                    path.wrappedValue = url.path
                }
            }
            .accessibilityLabel("Choose \(title)")
        }
    }

    private var liveSavedProfile: DoriProfile? {
        guard let id = originalProfile?.id else { return nil }
        return model.profiles.first(where: { $0.id == id }) ?? originalProfile
    }

    private var blocksStore: BlocksProfileStore? {
        guard let id = originalProfile?.id else { return nil }
        return BlocksProfileStore(profileId: id) { profileId, transform in
            let saved = try model.settingsStore.update(id: profileId, transform: transform)
            model.reloadSettings()
            return saved
        }
    }

    private func syncSavedBlocks() {
        guard let saved = liveSavedProfile else { return }
        form.adoptSavedBlocksProfile(saved, baselineOwnerMention: &baselineOwnerMention)
        githubConnection?.adoptSaved(login: saved.github?.login)
    }

    private func makeGitHubConnection() {
        guard githubConnection == nil, let id = originalProfile?.id else { return }
        githubConnection = GitHubConnectionModel(
            account: model.githubAccount(profileId: id),
            login: liveSavedProfile?.github?.login,
            onSaved: { [model] _ in model.reloadSettings() }
        )
    }

    @ViewBuilder
    private func feedback(_ field: ProfileForm.Field?) -> some View {
        if invalidField == field && !message.isEmpty {
            Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() {
        do {
            try SlackProfileEditorState.saveProfile(
                form: &form,
                baselineOwnerMention: &baselineOwnerMention,
                editing: editing,
                store: model.settingsStore
            )
            model.reloadSettings()
            dismiss()
        } catch {
            invalidField = (error as? SettingsValidationError)?.formField
            message = error.localizedDescription
        }
    }
}
