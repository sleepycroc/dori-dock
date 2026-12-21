import DoriDockCore
import SwiftUI

struct ComposerView: View {
    let profile: DoriProfile
    let threadId: String?
    let locale: String
    @Environment(AppModel.self) private var model
    @State private var draft = MessageDraft()
    @State private var speech: SpeechRecognizer?

    private var listening: Bool {
        if case .listening = speech?.session.state { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(threadId == nil ? "New thread with \(profile.name)" : "Reply to \(profile.name)")
                .font(.subheadline.bold())
            if case .failed(let reason) = speech?.session.state {
                Text("Dictation failed: \(String(describing: reason)). You can still type your message.")
            }
            if let speech, listening {
                Text(speech.partialCaption.isEmpty ? "Listening…" : speech.partialCaption)
                    .foregroundStyle(.secondary)
            }
            if draft.reviewing { Text("Review your message before sending.").foregroundStyle(.secondary) }
            TextField("Message", text: $draft.text, axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
                .disabled(listening)
                .onSubmit { draft.review() }
            HStack {
                if !draft.reviewing {
                    Button(action: toggleMic) {
                        Label(listening ? "Stop dictation" : "Dictate", systemImage: listening ? "stop.fill" : "mic")
                    }
                }
                Spacer()
                if listening || !draft.text.isEmpty || draft.reviewing {
                    Button("Cancel") {
                        speech?.cancel()
                        draft.cancel()
                    }
                }
                if draft.reviewing {
                    Button("Send") {
                        guard model.selectedProfile == profile, model.selectedThreadId == threadId else { return }
                        draft.confirm { text, source, raw in
                            model.send(text: text, source: source, rawInput: raw, threadId: threadId) != nil
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.canSubmit)
                } else {
                    Button("Review") { draft.review() }
                        .disabled(listening || !draft.canSubmit)
                }
            }
        }
        .padding(14)
        .onChange(of: speech?.session.state) { _, state in
            if case .captured(let text) = state {
                draft.capture(text)
                speech?.cancel()
            }
        }
        .onDisappear { speech?.cancel() }
    }

    private func toggleMic() {
        if listening {
            speech?.stop()
        } else {
            let recognizer = SpeechRecognizer(locale: Locale(identifier: locale))
            speech = recognizer
            Task { await recognizer.start() }
        }
    }
}
