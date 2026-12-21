import AVFoundation
import DoriDockCore

struct ServerRecording: Sendable {
    private static let rate = 16_000
    private static let limit = Int(SpeechConfiguration().timeLimit * Double(rate))
    let server: SpeechServer
    let locale: String
    private(set) var samples: [Float] = []

    mutating func append(_ chunk: [Float]) {
        samples.append(contentsOf: chunk.prefix(Self.limit - samples.count))
    }

    static func tap(format: AVAudioFormat,
                    receive: @escaping @MainActor @Sendable (Float, [Float]?) -> Void) -> AVAudioNodeTapBlock? {
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
              let converter = AVAudioConverter(from: format, to: mono) else { return nil }
        converter.downmix = true
        return { buffer, _ in
            let level = SpeechRecognizer.rmsDecibels(buffer)
            let chunk = convert(buffer, using: converter)
            DispatchQueue.main.async { receive(level, chunk) }
        }
    }

    private static func convert(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter) -> [Float]? {
        let format = converter.outputFormat
        let frames = ceil(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames) + 1)
        else { return nil }
        var supplied = false
        let status = converter.convert(to: output, error: nil) { _, state in
            guard !supplied else {
                state.pointee = .noDataNow
                return nil
            }
            supplied = true
            state.pointee = .haveData
            return buffer
        }
        guard status != .error, let channel = output.floatChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: channel[0], count: Int(output.frameLength)))
    }

    func transcribe() async throws -> String {
        try Task.checkCancellation()
        let wav = try WAVEncoder.encode(samples: samples, sampleRate: Self.rate)
        let request = try server.transcriptionRequest(wav: wav, locale: locale, apiKey: SpeechKeychain.recognition.read())
        return try TranscriptionResponse.parse(await SpeechClient.send(request))
    }
}
