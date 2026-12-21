import DoriDockCore
import SwiftUI

struct PreferencesSection: View {
    @Environment(AppModel.self) private var model
    @State private var locale = ""
    @State private var errorMessage = ""

    var body: some View {
        Section("Preferences") {
            LabeledContent("Listening shortcut", value: "⌥ Space")
            HStack {
                TextField("Speech locale", text: $locale, prompt: Text(DockSettings().speechLocale))
                Button("Save locale") { save() }
                    .disabled(locale == model.settings.speechLocale)
            }
            if !errorMessage.isEmpty {
                Text(errorMessage).foregroundStyle(.red)
            }
        }
        .onAppear { locale = model.settings.speechLocale }
    }

    private func save() {
        do {
            var settings = try model.settingsStore.load()
            let value = locale.trimmingCharacters(in: .whitespacesAndNewlines)
            settings.speechLocale = value.isEmpty ? DockSettings().speechLocale : value
            try model.settingsStore.save(settings)
            model.reloadSettings()
            locale = model.settings.speechLocale
            errorMessage = ""
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
