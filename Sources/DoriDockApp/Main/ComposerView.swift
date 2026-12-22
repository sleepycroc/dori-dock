import DoriDockCore
import SwiftUI

/// Binds the composer to the selected Dori and thread, keeping a separate draft per target.
struct ThreadComposer: View {
    let profile: DoriProfile
    var compact = false
    @Environment(AppModel.self) private var model

    var body: some View {
        composer
    }

    private var composer: some View {
        @Bindable var model = model
        let thread = model.selectedThreadId
        let locale = model.settings.speechLocale
        return ComposerView(
            profile: profile, threadId: thread, locale: locale, compact: compact,
            draft: $model.drafts[dynamicMember: \ConversationDrafts[profile.id, thread]]
        )
        .id(ComposerTarget(profile: profile, thread: thread, locale: locale))
    }
}

private struct ComposerTarget: Hashable {
    let profile: DoriProfile
    let thread: String?
    let locale: String
}

struct ComposerView: View {
    let profile: DoriProfile
    let threadId: String?
    let locale: String
    let compact: Bool
    @Environment(AppModel.self) private var model
    @Binding var draft: MessageDraft
    @State private var speech: SpeechRecognizer?
    @State private var sending = false
    @State private var focused = false

    private var listening: Bool {
        if case .listening = speech?.session.state { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            hint
            HStack(alignment: .bottom, spacing: 8) {
                micButton
                ComposerTextView(text: $draft.text, focused: $focused, maxLines: compact ? 4 : 8,
                                 enabled: !listening && !sending, onSubmit: { send(alternate: false) },
                                 onAlternateSubmit: { send(alternate: true) })
                    .overlay(alignment: .topLeading) {
                        if draft.text.isEmpty {
                            Text(placeholder)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 4)
                if (listening || !draft.text.isEmpty) && !sending {
                    Button(action: discard) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .help("Discard")
                }
                sendModeControl
                sendControl
            }
            .buttonStyle(.plain)
            .padding(.leading, 10)
            .padding(.trailing, 6)
            .padding(.vertical, 5)
            .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(focused ? Color.accentColor.opacity(0.6) : Color.secondary.opacity(0.25))
            )
        }
        .padding(compact ? 10 : 14)
        .onAppear { focused = true }
        .onChange(of: speech?.session.state) { _, state in
            if case .captured(let text) = state {
                draft.capture(text)
                speech?.cancel()
                focused = true
            }
        }
        .onDisappear { speech?.cancel() }
    }

    private var placeholder: String {
        threadId == nil ? "Ask \(profile.name) something new…" : "Reply to \(profile.name)…"
    }

    private var canSend: Bool { draft.canSubmit && !listening && !sending }

    @ViewBuilder
    private var hint: some View {
        if case .failed(let reason) = speech?.session.state {
            Label(reason.panelMessage, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        } else if let speech, listening {
            Label(speech.partialCaption.isEmpty ? "Listening…" : speech.partialCaption, systemImage: "waveform")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        } else if draft.reviewing, draft.source == .voice {
            Text("Check the transcript, edit it if needed, then press Return to send.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var micButton: some View {
        Button(action: toggleMic) {
            Image(systemName: listening ? "stop.circle.fill" : "mic")
                .font(.system(size: 16))
                .foregroundStyle(listening ? Color.red : Color.secondary)
                .frame(width: 22, height: 24)
        }
        .help(listening ? "Stop dictation" : "Dictate")
        .accessibilityLabel(listening ? "Stop dictation" : "Dictate")
    }

    @ViewBuilder
    private var sendModeControl: some View {
        if case .omoThread(_, let mode, _) = profile.delivery {
            SendModeMenu(defaultMode: mode, choice: $draft.mode)
                .disabled(sending)
        }
    }

    @ViewBuilder
    private var sendControl: some View {
        if sending {
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 24)
                .help("Sending…")
                .accessibilityLabel("Sending")
        } else {
            Button { send(alternate: false) } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.5))
                    .frame(width: 22, height: 24)
            }
            .disabled(!canSend)
            .help(sendHelp)
            .accessibilityLabel("Send")
        }
    }

    private var sendHelp: String {
        guard let mode = profile.delivery.sendMode(choice: draft.mode, alternate: false) else { return "Send (Return)" }
        return "Send as \(mode.title) (Return). Command-Return sends as \(mode.other.title)."
    }

    private func send(alternate: Bool) {
        guard canSend, model.canSend(to: profile, threadId: threadId) else { return }
        draft.review()
        guard let submission = draft.submission else { return }
        let mode = profile.delivery.sendMode(choice: draft.mode, alternate: alternate)
        sending = true
        Task {
            let sent = await model.send(
                text: submission.text, source: submission.source, rawInput: submission.rawInput,
                threadId: threadId, mode: mode
            )
            sending = false
            if sent != nil { draft.cancel() }
        }
    }

    private func discard() {
        guard !sending else { return }
        speech?.cancel()
        draft.cancel()
    }

    private func toggleMic() {
        if listening {
            speech?.stop()
        } else {
            let recognizer = SpeechRecognizer(locale: Locale(identifier: locale), engine: model.settings.voice.recognition)
            speech = recognizer
            Task { await recognizer.start() }
        }
    }
}
