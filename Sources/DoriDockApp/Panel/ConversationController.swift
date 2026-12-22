import DoriDockCore
import Foundation
import Observation

@MainActor
@Observable
final class ConversationController {
    private let model: AppModel
    private let speaker: ReplySpeaker
    private var loop = ConversationLoop()
    private var profile: DoriProfile?
    private var recognizer: SpeechRecognizer?
    @ObservationIgnored private var window: Task<Void, Never>?

    var state: ConversationLoop.State { loop.state }
    var session: ListeningSession.State? { recognizer?.session.state }
    var caption: String { recognizer?.partialCaption ?? "" }

    init(model: AppModel, speaker: ReplySpeaker) {
        self.model = model
        self.speaker = speaker
    }

    func toggle(threadId: String?) {
        if state.active {
            handle(.hotkey)
            return
        }
        guard let profile = model.selectedProfile else { return }
        self.profile = profile
        loop = ConversationLoop(speakReplies: model.settings.voice.speakReplies)
        handle(.start(threadId: threadId))
        keepSelection()
    }

    func cancel() {
        handle(.cancel)
    }

    func reset() {
        window?.cancel()
        recognizer?.cancel()
        recognizer = nil
        if case .speaking = state { speaker.stop() }
        speaker.onFinish = nil
        profile = nil
        loop = ConversationLoop()
    }

    func keepSelection() {
        guard state.active, profile == model.selectedProfile else { return }
        if model.selectedThreadId != state.threadId {
            model.selectThread(state.threadId)
        }
    }

    func messagesChanged(_ messages: [DockMessage]) {
        guard state.active else { return }
        handle(.replies(messages))
    }

    func playbackChanged() {
        switch state {
        case .speaking(_, let id):
            guard speaker.speakingId != id else { return }
            if let error = speaker.lastError {
                handle(.failed(error))
            } else {
                handle(.hotkey)
            }
        case .listening:
            speaker.stop()
        case .off, .ended, .waiting, .confirming:
            break
        }
    }

    func speechChanged() {
        guard let recognizer else { return }
        switch recognizer.session.state {
        case .listening, .sent, .cancelled:
            return
        case .idle:
            handle(.emptyTurn)
        case .failed(let failure):
            handle(.failed(failure.panelMessage))
        case .captured(let text):
            handle(.captured(text: text, now: .now))
            guard case .confirming(_, _, let deadline) = state else { return }
            window = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
                catch { return }
                guard !Task.isCancelled else { return }
                self?.handle(.cancelWindowElapsed)
            }
        }
    }

    private func handle(_ event: ConversationLoop.Event) {
        guard profile == model.selectedProfile, model.settings.voice.autoSend else {
            reset()
            return
        }
        for effect in loop.handle(event) {
            perform(effect)
        }
    }

    private func perform(_ effect: ConversationLoop.Effect) {
        switch effect {
        case .startListening:
            window?.cancel()
            speaker.stop()
            let input = SpeechRecognizer(locale: Locale(identifier: model.settings.speechLocale),
                                         engine: model.settings.voice.recognition)
            recognizer = input
            Task { [weak self] in
                guard self?.recognizer === input else { return }
                await input.start()
                guard self?.recognizer === input else { return }
                self?.speechChanged()
            }
        case .stopListening:
            if case .listening = state {
                if session == .idle { handle(.emptyTurn) }
                else { recognizer?.stop() }
            } else {
                recognizer?.cancel()
                recognizer = nil
            }
        case .send(let text, let threadId):
            // Capture any outstanding reply before advancing the send watermark.
            messagesChanged(model.messages)
            let started = Date.now
            Task { [weak self] in
                guard let self else { return }
                // The loop ignores a late result once the owner has moved on.
                guard let id = await model.send(text: text, source: .voice, threadId: threadId) else {
                    handle(.sendFailed(model.lastError ?? "Could not send."))
                    return
                }
                let sent = model.messages.last { $0.role == .owner && $0.source == .voice && $0.threadId == id }
                handle(.sent(threadId: id, at: sent?.createdAt ?? started))
                messagesChanged(model.messages)
            }
        case .speak(let message):
            let sentences = SpokenText.sentences(message.text)
            guard !sentences.isEmpty else {
                handle(.speechFinished(messageId: message.id))
                return
            }
            speaker.onFinish = { [weak self] id in
                self?.handle(.speechFinished(messageId: id))
            }
            speaker.speak(sentences, locale: model.settings.speechLocale, id: message.id,
                          engine: model.settings.voice.speech)
        case .stopSpeaking:
            speaker.stop()
        case .openThread(let id):
            model.openThread(id, profileId: profile?.id)
        case .end(let reason):
            window?.cancel()
            speaker.onFinish = nil
            profile = nil
            if case .error(let message) = reason { model.lastError = message }
        }
    }
}
