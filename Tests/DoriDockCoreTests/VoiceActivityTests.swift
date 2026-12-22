import DoriDockCore
import Testing

struct VoiceActivityTests {
    @Test(arguments: [Float(-65), -40])
    func speechTracksRoomLevelAndBridgesShortDips(background: Float) {
        var activity = VoiceActivity()
        activity.sample(time: 0, levelDecibels: background + 8)
        activity.sample(time: 0.1, levelDecibels: background)
        activity.sample(time: 0.2, levelDecibels: background + 20)
        activity.sample(time: 0.4, levelDecibels: background + 9)
        #expect(!activity.hasHeardSpeech)

        let onset = activity.sample(time: 0.5, levelDecibels: background + 13)
        let dip = activity.sample(time: 0.55, levelDecibels: background)
        let silence = activity.sample(time: 0.8, levelDecibels: background)
        #expect(onset)
        #expect(dip)
        #expect(!silence)
        #expect(activity.lastSpeechTime == 0.5)
    }

    @Test func transcriptExtendsSpeechWithoutLoudAudio() {
        var activity = VoiceActivity()
        activity.sample(time: 0, levelDecibels: -45)
        activity.recordTranscriptChange(at: 1)
        activity.sample(time: 1.5, levelDecibels: -45)
        #expect(activity.hasHeardSpeech)
        #expect(activity.lastSpeechTime == 1)
    }
}
