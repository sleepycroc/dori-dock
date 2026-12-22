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
    @ObservationIgnored private var activity = VoiceActivity()
    @ObservationIgnored private var endpoint: EndOfSpeech?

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
        request.taskHint = .dictation
        request.addsPunctuation = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request
        let tap = Self.audioTap(for: request) { [weak self] level in
            guard let self, self.attempt == id else { return }
            self.receive(level: level)
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: tap)
        do {
            engine.prepare()
            try engine.start()
        } catch {
            complete(.fail(.audioInputUnavailable))
            return
        }

        activity = VoiceActivity()
        endpoint = EndOfSpeech(start: ProcessInfo.processInfo.systemUptime)
        task = recognizer.recognitionTask(with: request) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let errorCode = (error as NSError?)?.code
            DispatchQueue.main.async {
                guard let self, self.attempt == id else { return }
                // Speech reports "no speech detected" as error 1110; words heard earlier still count.
                if errorCode == 1110, self.partialCaption.isEmpty {
                    self.discardEmptyTurn()
                    return
                }
                if let text, text != self.partialCaption, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.activity.recordTranscriptChange(at: ProcessInfo.processInfo.systemUptime)
                    self.session.handle(.partial(text))
                }
                if errorCode != nil {
                    self.complete(.fail(.recognitionFailed))
                } else if final {
                    self.complete(.finish)
                }
            }
        }
    }

    // The audio engine invokes the tap off the main actor.
    private nonisolated static func audioTap(
        for request: SFSpeechAudioBufferRecognitionRequest,
        report: @escaping @MainActor @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            let level = rmsDecibels(buffer)
            DispatchQueue.main.async { report(level) }
        }
    }

    private nonisolated static func rmsDecibels(_ buffer: AVAudioPCMBuffer) -> Float {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0, let data = buffer.floatChannelData else { return -.infinity }
        let stride = buffer.stride
        var energy: Float = 0
        for channel in 0..<channels {
            let samples = data[channel]
            for frame in 0..<frames {
                let sample = samples[frame * stride]
                energy += sample * sample
            }
        }
        return 10 * log10(energy / Float(frames * channels))
    }

    private func receive(level: Float) {
        guard let endpoint else { return }
        let now = ProcessInfo.processInfo.systemUptime
        activity.sample(time: now, levelDecibels: level)
        switch endpoint.decision(now: now, lastSpeech: activity.lastSpeechTime, transcript: partialCaption) {
        case .keepListening:
            break
        case .endOfSpeech, .timeLimit:
            stop()
        case .noSpeech:
            discardEmptyTurn()
        }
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

    private func discardEmptyTurn() {
        resetAudio()
        session = ListeningSession()
    }

    private func endInput() {
        endpoint = nil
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
