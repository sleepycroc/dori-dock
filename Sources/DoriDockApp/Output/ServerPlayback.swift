import AVFoundation
import DoriDockCore

@MainActor
final class ServerPlayback: NSObject, AVAudioPlayerDelegate {
    private let server: SpeechServer
    private let complete: @MainActor (ServerPlayback, String?) -> Void
    private var remaining: ArraySlice<String>
    private var key: String?
    private var fetch: Task<Void, Never>?
    private var ready: Data?
    private var player: AVAudioPlayer?

    init(server: SpeechServer, sentences: [String],
         complete: @escaping @MainActor (ServerPlayback, String?) -> Void) {
        self.server = server
        remaining = sentences[...]
        self.complete = complete
    }

    func start() {
        do {
            key = try SpeechKeychain.speech.read()
            advance()
        } catch {
            complete(self, error.localizedDescription)
        }
    }

    func stop() {
        fetch?.cancel()
        fetch = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        ready = nil
    }

    // Either the download or the player can finish first. Keep one sentence ahead.
    private func advance() {
        if player == nil, let ready {
            self.ready = nil
            do {
                let audio = try AVAudioPlayer(data: ready)
                audio.delegate = self
                player = audio
                guard audio.play() else { return complete(self, "Could not play the speech audio.") }
            } catch {
                return complete(self, error.localizedDescription)
            }
        }

        guard fetch == nil, ready == nil else { return }
        guard let sentence = remaining.popFirst() else {
            if player == nil { complete(self, nil) }
            return
        }
        fetch = Task { [weak self, server, key] in
            do {
                let request = try server.speechRequest(input: sentence, apiKey: key)
                let data = try await SpeechClient.send(request)
                guard let self, !Task.isCancelled else { return }
                self.fetch = nil
                self.ready = data
                self.advance()
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.complete(self, error.localizedDescription)
            }
        }
    }

    // The player may call its delegate off the main thread; hop back before touching state.
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let source = ObjectIdentifier(player)
        Task { @MainActor in self.finished(source, failure: flag ? nil : "Speech playback stopped unexpectedly.") }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let source = ObjectIdentifier(player)
        let failure = error?.localizedDescription ?? "Could not decode the speech audio."
        Task { @MainActor in self.finished(source, failure: failure) }
    }

    private func finished(_ source: ObjectIdentifier, failure: String?) {
        guard let player, ObjectIdentifier(player) == source else { return }
        if let failure { return complete(self, failure) }
        self.player = nil
        advance()
    }
}
