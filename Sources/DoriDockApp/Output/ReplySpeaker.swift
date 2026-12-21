import AVFoundation
import DoriDockCore
import Observation

@MainActor
@Observable
final class ReplySpeaker {
    private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var delegate: PlaybackDelegate?
    @ObservationIgnored private var playback: ServerPlayback?
    private(set) var speakingId: String?
    private(set) var lastError: String?
    var onFinish: (@MainActor (String) -> Void)?

    func speak(_ sentences: [String], locale: String, id: String, engine: SpeechEngine = .system) {
        stop()
        lastError = nil
        guard !sentences.isEmpty else { return }
        switch engine {
        case .server(let server):
            let stream = ServerPlayback(server: server, sentences: sentences) { [weak self] source, error in
                guard let self, self.playback === source else { return }
                self.lastError = error
                self.stop()
                if error == nil { self.onFinish?(id) }
            }
            playback = stream
            speakingId = id
            stream.start()
        case .system:
            speakUsingSystem(sentences, locale: locale, id: id)
        }
    }

    private func speakUsingSystem(_ sentences: [String], locale: String, id: String) {
        let voice = AVSpeechSynthesisVoice(language: locale)
        let utterances = sentences.map { sentence in
            let utterance = AVSpeechUtterance(string: sentence)
            utterance.voice = voice
            return utterance
        }
        guard let last = utterances.last else { return }

        let playback = PlaybackDelegate(utterances: utterances, last: last) { [weak self] source, finished in
            // A queued callback can arrive after stop or even a replay of the same message.
            guard let self, self.delegate === source else { return }
            self.delegate = nil
            self.speakingId = nil
            if finished { self.onFinish?(id) }
        }
        delegate = playback
        synthesizer.delegate = playback
        speakingId = id
        for utterance in utterances {
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        guard speakingId != nil else { return }
        playback?.stop()
        playback = nil
        delegate = nil
        speakingId = nil
        synthesizer.stopSpeaking(at: .immediate)
    }
}

@MainActor
private final class PlaybackDelegate: NSObject, AVSpeechSynthesizerDelegate {
    private let members: Set<ObjectIdentifier>
    private let finalUtterance: ObjectIdentifier
    private let complete: @MainActor (PlaybackDelegate, Bool) -> Void

    init(utterances: [AVSpeechUtterance], last: AVSpeechUtterance,
         complete: @escaping @MainActor (PlaybackDelegate, Bool) -> Void) {
        members = Set(utterances.map(ObjectIdentifier.init))
        finalUtterance = ObjectIdentifier(last)
        self.complete = complete
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard ObjectIdentifier(utterance) == finalUtterance else { return }
        Task { @MainActor in complete(self, true) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard members.contains(ObjectIdentifier(utterance)) else { return }
        Task { @MainActor in complete(self, false) }
    }
}
