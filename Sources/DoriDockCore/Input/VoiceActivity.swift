import Foundation

public struct SpeechConfiguration: Sendable {
    public var calibration: TimeInterval = 0.3
    public var marginDecibels: Float = 11
    public var hangover: TimeInterval = 0.12
    public var silence: TimeInterval = 1
    public var unfinishedSilence: TimeInterval = 2
    public var noSpeechTimeout: TimeInterval = 8
    public var timeLimit: TimeInterval = 55

    public init() {}
}

public struct VoiceActivity: Sendable {
    private let configuration: SpeechConfiguration
    private var firstSample: TimeInterval?
    private var noiseFloor: Float = 0
    private var lastLoudSample: TimeInterval?
    public private(set) var lastSpeechTime: TimeInterval?
    public var hasHeardSpeech: Bool { lastSpeechTime != nil }

    public init(configuration: SpeechConfiguration = .init()) {
        self.configuration = configuration
    }

    public mutating func recordTranscriptChange(at time: TimeInterval) {
        lastSpeechTime = time
    }

    @discardableResult
    public mutating func sample(time: TimeInterval, levelDecibels: Float) -> Bool {
        // Digital silence during microphone startup is not a useful room baseline.
        guard levelDecibels > -100 else { return inHangover(at: time) }
        let start = firstSample ?? time
        firstSample = start
        noiseFloor = min(noiseFloor, levelDecibels)
        guard time - start >= configuration.calibration else { return false }

        if levelDecibels > noiseFloor + configuration.marginDecibels {
            lastLoudSample = time
            lastSpeechTime = time
            return true
        }
        // Follow quieter samples immediately, but let the baseline rise slowly.
        noiseFloor += (levelDecibels - noiseFloor) * 0.02
        return inHangover(at: time)
    }

    private func inHangover(at time: TimeInterval) -> Bool {
        guard let lastLoudSample else { return false }
        return time - lastLoudSample < configuration.hangover
    }
}
