import AVFoundation
import DoriDockCore
import Foundation
import Observation
import Speech

@MainActor
@Observable
final class SpeechRecognizer {
    private(set) var session = ListeningSession()

    var partialCaption: String {
        guard case .listening(let caption) = session.state else { return "" }
        return caption
    }

    private let recognizer: SFSpeechRecognizer?
    private let engine = AVAudioEngine()
    @ObservationIgnored private var attempt: UUID?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?

    init(locale: Locale = Locale(identifier: "ko-KR")) {
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    isolated deinit {
        resetAudio()
    }

    func start() async {
        guard attempt == nil else { return }
        session.handle(.start)
        guard case .listening = session.state else { return }
        let id = UUID()
        attempt = id

        let speechAllowed = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard attempt == id else { return }
        guard speechAllowed, await AVCaptureDevice.requestAccess(for: .audio) else {
            if attempt == id { complete(.fail(.permissionDenied)) }
            return
        }
        guard attempt == id else { return }
        guard let recognizer, recognizer.isAvailable else {
            complete(.fail(.recognizerUnavailable))
            return
        }

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            complete(.fail(.audioInputUnavailable))
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.audioTap(for: request))
        do {
            engine.prepare()
            try engine.start()
        } catch {
            complete(.fail(.audioInputUnavailable))
            return
        }

        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let failed = error != nil
            DispatchQueue.main.async {
                guard let self, self.attempt == id else { return }
                if failed {
                    self.complete(.fail(.recognitionFailed))
                    return
                }
                if let text { self.session.handle(.partial(text)) }
                if final {
                    self.complete(.finish)
                }
            }
        }
    }

    // The audio engine invokes the tap off the main actor.
    private nonisolated static func audioTap(for request: SFSpeechAudioBufferRecognitionRequest) -> AVAudioNodeTapBlock {
        { buffer, _ in request.append(buffer) }
    }

    func stop() {
        guard attempt != nil else { return }
        // End input but keep receiving results until Speech finalizes the last words.
        if task == nil {
            complete(.finish)
        } else {
            session.handle(.stop)
            endInput()
        }
    }

    func cancel() {
        complete(.cancel)
    }

    func edit(_ text: String) {
        session.handle(.edit(text))
    }

    func confirm() {
        session.handle(.confirm)
    }

    private func complete(_ event: ListeningSession.Event) {
        resetAudio()
        session.handle(event)
    }

    private func endInput() {
        guard let request else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request.endAudio()
        self.request = nil
    }

    private func resetAudio() {
        attempt = nil
        endInput()
        task?.cancel()
        task = nil
    }
}
