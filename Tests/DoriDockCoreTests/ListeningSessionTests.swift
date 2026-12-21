import DoriDockCore
import Testing

struct ListeningSessionTests {
    @Test func uploadFailureAfterStopIsNotAnEmptyTurn() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.stop)
        session.handle(.fail(.serverFailed("Unknown model")))
        #expect(session.state == .failed(.serverFailed("Unknown model")))
    }

    @Test func recognitionErrorBeforeStopKeepsTrimmedWordsForReview() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial(" last words\n"))
        session.handle(.fail(.recognitionFailed))
        #expect(session.state == .captured("last words"))
    }

    @Test func blankCaptionDoesNotHideRecognitionFailure() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial(" \n"))
        session.handle(.fail(.recognitionFailed))
        #expect(session.state == .failed(.recognitionFailed))
    }

    @Test func partialWordsDoNotHidePermissionFailure() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial("hello"))
        session.handle(.fail(.permissionDenied))
        #expect(session.state == .failed(.permissionDenied))
    }

    @Test func recognitionErrorAfterStopKeepsPartialText() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial("last words"))
        session.handle(.stop)
        session.handle(.fail(.recognitionFailed))
        #expect(session.state == .captured("last words"))
    }

    @Test func recognitionErrorAfterStopWithoutSpeechReturnsToIdle() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.stop)
        session.handle(.fail(.recognitionFailed))
        #expect(session.state == .idle)
    }

    @Test func onlyConfirmationAfterFinishSendsTheLatestCaption() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial("first"))
        session.handle(.partial("final words"))
        session.handle(.confirm)
        #expect(session.state == .listening("final words"))

        session.handle(.finish)
        #expect(session.state == .captured("final words"))
        session.handle(.confirm)
        #expect(session.state == .sent("final words"))
    }

    @Test func editsSurviveLateCaptionsAndBlankEditsCannotBeSent() {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial("original"))
        session.handle(.finish)
        session.handle(.edit(" "))
        session.handle(.confirm)
        #expect(session.state == .captured(" "))

        session.handle(.edit("corrected"))
        session.handle(.partial("late"))
        session.handle(.confirm)
        #expect(session.state == .sent("corrected"))
    }

    @Test(arguments: [false, true])
    func cancellationDiscardsListeningOrCapturedText(afterFinish: Bool) {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial("discard"))
        if afterFinish { session.handle(.finish) }
        session.handle(.cancel)
        session.handle(.finish)
        session.handle(.confirm)
        #expect(session.state == .cancelled)
    }

    @Test(arguments: ["", " \n\t"])
    func emptyCaptureReturnsToIdleAndCannotSend(_ text: String) {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.partial(text))
        session.handle(.finish)
        #expect(session.state == .idle)
        session.handle(.confirm)
        #expect(session.state == .idle)
    }

    @Test(arguments: [
        ListeningSession.Failure.permissionDenied, .recognizerUnavailable, .recognitionFailed, .audioInputUnavailable,
    ])
    func failurePreservesReasonAndAllowsFreshStart(_ reason: ListeningSession.Failure) {
        var session = ListeningSession()
        session.handle(.start)
        session.handle(.fail(reason))
        session.handle(.partial("late"))
        session.handle(.finish)
        #expect(session.state == .failed(reason))

        session.handle(.start)
        #expect(session.state == .listening(""))
    }
}
