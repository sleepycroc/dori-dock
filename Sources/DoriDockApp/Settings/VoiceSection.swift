import DoriDockCore
import SwiftUI

private struct EngineDraft {
    let account: SpeechKeychain
    var usesServer = false
    var server = SpeechServer(baseURL: "", model: "")
    var newKey = ""
    var stored: Bool?
    var keyError = ""

    init(_ account: SpeechKeychain, engine: SpeechEngine) {
        self.account = account
        switch engine {
        case .system: break
        case .server(let configuration):
            usesServer = true
            server = configuration
        }
    }

    var engine: SpeechEngine { usesServer ? .server(server) : .system }

    mutating func checkKey() {
        do {
            stored = try account.containsKey()
            keyError = ""
        } catch {
            stored = nil
            keyError = error.localizedDescription
        }
    }

    mutating func removeKey() {
        do {
            try account.delete()
            newKey = ""
            stored = false
            keyError = ""
        } catch {
            keyError = error.localizedDescription
        }
    }

    mutating func saveKey() throws {
        guard usesServer, !newKey.isEmpty else { return }
        try account.save(newKey)
        stored = true
        newKey = ""
        keyError = ""
    }
}

private struct EngineEditor: View {
    @Binding var draft: EngineDraft

    var body: some View {
        Picker(draft.account == .speech ? "Speech output" : "Speech recognition", selection: $draft.usesServer) {
            Text("System").tag(false)
            Text("Server").tag(true)
        }
        if draft.usesServer {
            TextField("Base URL", text: $draft.server.baseURL, prompt: Text("http://127.0.0.1:8000/v1"))
            TextField("Model", text: $draft.server.model)
            if draft.account == .speech {
                TextField("Voice", text: $draft.server.voice)
            }
            SecureField("API key (optional)", text: $draft.newKey)
                .onAppear { draft.checkKey() }
            keyStatus
        }
    }

    @ViewBuilder private var keyStatus: some View {
        if let stored = draft.stored {
            HStack {
                Text(stored ? "Key stored in Keychain" : "No key stored")
                    .foregroundStyle(.secondary)
                Spacer()
                if stored {
                    Button("Remove key", role: .destructive) { draft.removeKey() }
                }
            }
        }
        if !draft.keyError.isEmpty {
            HStack {
                Text(draft.keyError).foregroundStyle(.red)
                Button("Retry") { draft.checkKey() }
            }
        }
    }
}

struct VoiceSection: View {
    @Environment(AppModel.self) private var model
    @State private var autoSend: Bool
    @State private var speakReplies: Bool
    @State private var recognition: EngineDraft
    @State private var speech: EngineDraft
    @State private var errorMessage = ""

    init(settings: VoiceSettings) {
        _autoSend = State(initialValue: settings.autoSend)
        _speakReplies = State(initialValue: settings.speakReplies)
        _recognition = State(initialValue: EngineDraft(.recognition, engine: settings.recognition))
        _speech = State(initialValue: EngineDraft(.speech, engine: settings.speech))
    }

    var body: some View {
        Section("Voice") {
            Toggle("Send automatically when I stop talking", isOn: $autoSend)
            Toggle("Read replies aloud", isOn: $speakReplies)
            EngineEditor(draft: $recognition)
            EngineEditor(draft: $speech)
            Button("Save") { save() }
            if !errorMessage.isEmpty {
                Text(errorMessage).foregroundStyle(.red)
            }
        }
    }

    private func save() {
        do {
            var settings = try model.settingsStore.load()
            let previous = settings.voice
            settings.voice = VoiceSettings(
                autoSend: autoSend, speakReplies: speakReplies,
                recognition: recognition.engine, speech: speech.engine
            )
            try model.settingsStore.validate(settings)
            // A stored key must never follow the owner to a different server unless they enter a new one.
            for (draft, old) in [(recognition, previous.recognition), (speech, previous.speech)]
            where draft.usesServer && draft.newKey.isEmpty {
                if case .server(let server) = old, server.baseURL == draft.server.baseURL { continue }
                if try draft.account.containsKey() {
                    errorMessage = "Enter a new \(draft.account.rawValue) key or remove the stored one before changing servers."
                    return
                }
            }
            try model.settingsStore.save(settings)
            model.reloadSettings()
            errorMessage = ""
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        do {
            try recognition.saveKey()
            try speech.saveKey()
        } catch {
            errorMessage = "Voice settings saved. Could not save an API key: \(error.localizedDescription)"
        }
    }
}
