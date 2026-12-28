import AppKit
import DoriDockCore
import SwiftUI

struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var form: ProfileForm
    @State private var baselineOwnerMention: SlackOwnerMention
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
            }
            .formStyle(.grouped)
            .onChange(of: form) { message = "" }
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

    @ViewBuilder
    private func feedback(_ field: ProfileForm.Field?) -> some View {
        if invalidField == field && !message.isEmpty {
            Text(message).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func save() {
        do {
            let profileToSave = try SlackProfileEditorState.profileForSave(
                form: &form,
                baselineOwnerMention: &baselineOwnerMention,
                editing: editing,
                store: model.settingsStore
            )
            if editing {
                try model.settingsStore.update(profileToSave)
            } else {
                try model.settingsStore.add(profileToSave)
            }
            model.reloadSettings()
            dismiss()
        } catch {
            invalidField = (error as? SettingsValidationError)?.formField
            message = error.localizedDescription
        }
    }
}
