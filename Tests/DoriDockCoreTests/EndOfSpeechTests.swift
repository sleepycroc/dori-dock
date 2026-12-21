import DoriDockCore
import Testing

struct EndOfSpeechTests {
    private let policy = EndOfSpeech(start: 10)

    @Test(arguments: ["the band", "좋아", "done.", ""])
    func ordinaryPauseEndsOneSecondAfterSpeech(_ text: String) {
        #expect(policy.decision(now: 14.99, lastSpeech: 14, transcript: text) == .keepListening)
        #expect(policy.decision(now: 15, lastSpeech: 14, transcript: text) == .endOfSpeech)
    }

    @Test(arguments: ["먼저 그리고", "그러니까", "어", "one AND \n", "because", "Um", "wait,", "wait...", "wait…"])
    func unfinishedPhraseAllowsTwoSeconds(_ text: String) {
        #expect(policy.decision(now: 15.99, lastSpeech: 14, transcript: text) == .keepListening)
        #expect(policy.decision(now: 16, lastSpeech: 14, transcript: text) == .endOfSpeech)
    }

    @Test func initialSilenceExpiresOnlyWithoutSpeech() {
        #expect(policy.decision(now: 17.99, lastSpeech: nil, transcript: "") == .keepListening)
        #expect(policy.decision(now: 18, lastSpeech: nil, transcript: "") == .noSpeech)
        #expect(policy.decision(now: 18, lastSpeech: 17.5, transcript: "") == .keepListening)
    }

    @Test func hardLimitStopsOngoingSpeech() {
        #expect(policy.decision(now: 64.99, lastSpeech: 64, transcript: "and") == .keepListening)
        #expect(policy.decision(now: 65, lastSpeech: 65, transcript: "and") == .timeLimit)
    }
}
