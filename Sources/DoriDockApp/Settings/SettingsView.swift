import DoriDockCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var editing: DoriProfile?
    @State private var removing: DoriProfile?
    @State private var errorMessage = ""
    @State private var phone: PhoneSettingsState?

    var body: some View {
        Form {
            PreferencesSection()
            VoiceSection(settings: model.settings.voice)
            if let phone {
                PhoneSection(state: phone)
            }
            Section("Dori profiles") {
                if model.profiles.isEmpty {
                    Text("Add a Dori profile to start a conversation.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.profiles) { profile in
                    profileRow(profile)
                }
                Button("Add profile…", systemImage: "plus") { adding = true }
                if !errorMessage.isEmpty {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 520)
        .onAppear {
            if phone == nil { phone = PhoneSettingsState(service: LivePhoneService(paths: model.paths)) }
        }
        .sheet(isPresented: $adding) { ProfileEditor(profile: nil) }
        .sheet(item: $editing) { profile in ProfileEditor(profile: profile) }
        .alert("Remove profile?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), presenting: removing) { profile in
            Button("Remove", role: .destructive) { remove(profile) }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("Unregister \(profile.name)? Its history and Dori hooks will remain on disk.")
        }
    }

    private func profileRow(_ profile: DoriProfile) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                DoriAvatar(name: profile.name, size: 26)
                Text(profile.name).font(.headline)
                Text(profile.id)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Spacer()
                Button("Edit…") { editing = profile }
                Button("Remove…", role: .destructive) { removing = profile }
            }
            ProfileActions(profile: profile).id(profile)
        }
        .buttonStyle(.bordered)
        .padding(.vertical, 4)
    }

    private func remove(_ profile: DoriProfile) {
        do {
            try model.settingsStore.remove(profile.id)
            model.reloadSettings()
            errorMessage = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
