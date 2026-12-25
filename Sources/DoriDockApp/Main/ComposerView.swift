import DoriDockCore
import SwiftUI
import UniformTypeIdentifiers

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
    @State private var focused = false
    @State private var editor = ComposerEditor()
    @State private var expanded: ComposerAttachment?

    private var listening: Bool {
        if case .listening = speech?.session.state { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            hint
            HStack(alignment: .bottom, spacing: 8) {
                Button("Attach files", systemImage: "paperclip", action: chooseFiles)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .help("Attach files")
                    .disabled(draft.busy || listening)
                micButton.disabled(draft.busy)
                ComposerTextView(draft: $draft, focused: $focused, editor: editor, maxLines: compact ? 4 : 8,
                                 enabled: !listening && !draft.busy, onSubmit: { send(alternate: false) },
                                 onAlternateSubmit: { send(alternate: true) }, onError: { model.lastError = $0 },
                                 onExpand: { expanded = $0 })
                    .overlay(alignment: .topLeading) {
                        if draft.text.isEmpty {
                            Text(placeholder)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, 4)
                if (listening || !draft.text.isEmpty) && !draft.busy {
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
        .contentShape(Rectangle())
        .onDrop(of: [.fileURL], isTargeted: nil, perform: dropFiles)
        .onAppear { focused = true }
        .onChange(of: speech?.session.state) { _, state in
            if case .captured(let text) = state {
                draft.capture(text)
                speech?.cancel()
                focused = true
            }
        }
        .onDisappear { speech?.cancel() }
        .sheet(item: $expanded) { token in
            ExpandedMedia(url: token.url, kind: token.kind)
        }
    }

    private var placeholder: String {
        threadId == nil ? "Ask \(profile.name) something new…" : "Reply to \(profile.name)…"
    }

    private var canSend: Bool { draft.canSubmit && !listening && !draft.busy }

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
                .disabled(draft.busy)
        }
    }

    @ViewBuilder
    private var sendControl: some View {
        if draft.busy {
            ProgressView()
                .controlSize(.small)
                .frame(width: 22, height: 24)
                .help("Preparing message…")
                .accessibilityLabel("Preparing message")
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
        guard canSend else { return }
        draft.review()
        guard let submission = draft.submission else { return }
        let mode = profile.delivery.sendMode(choice: draft.mode, alternate: alternate)
        draft.busy = true
        Task {
            defer { draft.busy = false }
            guard model.canSend(to: profile, threadId: threadId) else {
                return
            }
            let sent = await model.send(
                text: submission.text, source: submission.source, rawInput: submission.rawInput,
                threadId: threadId, mode: mode, attachments: submission.attachments
            )
            if sent != nil { draft.cancel() }
        }
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, !draft.busy { editor.view?.insertFiles(panel.urls) }
    }

    private func dropFiles(_ providers: [NSItemProvider]) -> Bool {
        guard !draft.busy, !listening, !providers.isEmpty, let view = editor.view else { return false }
        let selection = view.selectedRange()
        draft.busy = true
        Task {
            let files = await ComposerPasteboard.droppedFiles(providers)
            draft.busy = false
            if files.count == providers.count, editor.view === view {
                // The shared lock disabled editing while the providers loaded.
                view.isEditable = true
                view.setSelectedRange(selection)
                view.insertFiles(files)
            } else {
                model.lastError = "Could not read the dropped files. Use Attach files to choose them again."
            }
        }
        return true
    }

    private func discard() {
        guard !draft.busy else { return }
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
