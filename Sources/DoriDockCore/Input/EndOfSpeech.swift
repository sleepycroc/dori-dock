import Foundation

public struct EndOfSpeech: Sendable {
    public enum Decision: Equatable, Sendable {
        case keepListening, endOfSpeech, noSpeech, timeLimit
    }

    private static let unfinishedWords: Set<String> = [
        "그리고", "그래서", "근데", "그런데", "그러니까", "그러면", "하고", "음", "어", "아",
        "and", "but", "so", "because", "or", "then", "um", "uh", "like",
    ]

    private let start: TimeInterval
    private let configuration: SpeechConfiguration

    public init(start: TimeInterval, configuration: SpeechConfiguration = .init()) {
        self.start = start
        self.configuration = configuration
    }

    public func decision(now: TimeInterval, lastSpeech: TimeInterval?, transcript: String) -> Decision {
        let elapsed = now - start
        if elapsed >= configuration.timeLimit { return .timeLimit }
        guard let lastSpeech else {
            return elapsed >= configuration.noSpeechTimeout ? .noSpeech : .keepListening
        }
        let pause = now - lastSpeech
        guard pause >= min(configuration.silence, configuration.unfinishedSilence) else { return .keepListening }
        let threshold = Self.isUnfinished(transcript) ? configuration.unfinishedSilence : configuration.silence
        return pause >= threshold ? .endOfSpeech : .keepListening
    }

    private static func isUnfinished(_ transcript: String) -> Bool {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix(",") || text.hasSuffix("...") || text.hasSuffix("…") { return true }
        guard let word = text.split(whereSeparator: \.isWhitespace).last else { return false }
        return unfinishedWords.contains(word.lowercased())
    }
}
