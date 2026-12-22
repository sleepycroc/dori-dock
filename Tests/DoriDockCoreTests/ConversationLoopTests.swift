import DoriDockCore
import Foundation
import Testing

struct ConversationLoopTests {
    private let now = Date(timeIntervalSince1970: 100)

    private func reply(_ offset: TimeInterval, role: MessageRole = .dori, thread: String = "chat") -> DockMessage {
        DockMessage(id: "\(role)-\(offset)", threadId: thread, role: role, text: "Answer",
                    source: .cli, createdAt: now.addingTimeInterval(offset))
    }

    private func confirming(speakReplies: Bool = true) -> ConversationLoop {
        var loop = ConversationLoop(speakReplies: speakReplies)
        loop.handle(.start(threadId: "chat"))
        loop.handle(.captured(text: "Hi", now: now))
        return loop
    }

    private func waiting(speakReplies: Bool = true) -> ConversationLoop {
        var loop = confirming(speakReplies: speakReplies)
        loop.handle(.cancelWindowElapsed)
        loop.handle(.sent(threadId: "chat", at: now))
        return loop
    }

    @Test func hotkeyFinalizesBeforeSendingOriginalWordsOnce() {
        var loop = ConversationLoop()
        #expect(loop.handle(.hotkey) == [.startListening])
        #expect(loop.state == .listening(threadId: nil))
        #expect(loop.handle(.hotkey) == [.stopListening])
        #expect(loop.handle(.captured(text: " More Details? ", now: now)) == [.stopListening])
        let pending = ConversationLoop.State.confirming(
            text: "More Details?", threadId: nil, deadline: now.addingTimeInterval(1.5)
        )
        #expect(loop.state == pending)
        #expect(loop.handle(.cancelWindowElapsed) == [.send(text: "More Details?", threadId: nil)])
        #expect(loop.state == pending)
        #expect(loop.handle(.cancelWindowElapsed).isEmpty)
        #expect(loop.handle(.sent(threadId: "new", at: now)).isEmpty)
        #expect(loop.state == .waiting(threadId: "new"))
    }

    @Test(arguments: [
        " STOP!?\n", "End Conversation.", "goodbye\u{3002}", "\u{ADF8}\u{B9CC}",
        "\u{ADF8}\u{B9CC}\u{D574}", "\u{C885}\u{B8CC}", "\u{B300}\u{D654} \u{C885}\u{B8CC}", "\u{B05D}",
    ])
    func exactStopCommandEndsWithoutSending(_ phrase: String) {
        var loop = ConversationLoop()
        loop.handle(.start(threadId: "chat"))
        #expect(loop.handle(.captured(text: phrase, now: now)) == [.stopListening, .end(.stopPhrase)])
        #expect(loop.state == .ended(.stopPhrase))
        #expect(loop.handle(.cancelWindowElapsed).isEmpty)
    }

    @Test(arguments: ["Details!", "\u{C790}\u{C138}\u{D788}?"])
    func detailsNeedsAnOpenThread(_ command: String) {
        var loop = ConversationLoop()
        loop.handle(.hotkey)
        #expect(loop.handle(.captured(text: command, now: now)) == [.startListening])
        #expect(loop.state == .listening(threadId: nil))
        loop.handle(.cancel)
        loop.handle(.start(threadId: "chat"))
        let effects = loop.handle(.captured(text: command, now: now))
        #expect(effects == [.openThread("chat"), .stopListening, .end(.stopPhrase)])
        #expect(loop.state == .ended(.stopPhrase))
    }

    @Test(arguments: [ConversationLoop.Event.cancel, .hotkey])
    func undoRestartsCaptureAndIgnoresExpiredWindow(_ event: ConversationLoop.Event) {
        var loop = confirming()
        #expect(loop.handle(event) == [.startListening])
        #expect(loop.state == .listening(threadId: "chat"))
        #expect(loop.handle(.cancelWindowElapsed).isEmpty)
        #expect(loop.handle(.sent(threadId: "old", at: now)).isEmpty)
        #expect(loop.state == .listening(threadId: "chat"))
    }

    @Test func sendFailureEndsAndAllowsRestart() {
        var loop = confirming()
        #expect(loop.handle(.cancelWindowElapsed) == [.send(text: "Hi", threadId: "chat")])
        #expect(loop.handle(.sendFailed("offline")) == [.end(.error("offline"))])
        #expect(loop.state == .ended(.error("offline")))
        #expect(loop.handle(.hotkey) == [.startListening])
        #expect(loop.state == .listening(threadId: nil))
    }

    @Test func onlyFreshDoriMessagesOnCurrentThreadStartPlayback() {
        var loop = waiting()
        let ignored = [reply(-1), reply(0), reply(1, thread: "other"),
                       reply(2, role: .owner), reply(3, role: .lane), reply(4, role: .system)]
        #expect(loop.handle(.replies(ignored)).isEmpty)
        #expect(loop.state == .waiting(threadId: "chat"))
        #expect(loop.handle(.replies([reply(1)])) == [.speak(reply(1))])
        #expect(loop.state == .speaking(threadId: "chat", messageId: reply(1).id))
    }

    @Test func snapshotsMergeChronologicallyWithoutRepeatingPlayback() {
        var loop = waiting()
        let first = reply(1), second = reply(2), last = reply(3)
        #expect(loop.handle(.replies([last, first, first])) == [.speak(first)])
        #expect(loop.handle(.replies([second, first, last])).isEmpty)
        #expect(loop.handle(.speechFinished(messageId: last.id)).isEmpty)
        #expect(loop.handle(.speechFinished(messageId: first.id)) == [.speak(second)])
        #expect(loop.handle(.speechFinished(messageId: second.id)) == [.speak(last)])
        #expect(loop.handle(.speechFinished(messageId: last.id)) == [.startListening])
        #expect(loop.state == .listening(threadId: "chat"))
    }

    @Test func silentPlaybackWaitsForAReplyThenResumesOnce() {
        var loop = waiting(speakReplies: false)
        #expect(loop.handle(.replies([reply(1, role: .lane)])).isEmpty)
        #expect(loop.handle(.replies([reply(1), reply(2)])) == [.startListening])
        #expect(loop.state == .listening(threadId: "chat"))
        loop.handle(.captured(text: "Again", now: now))
        loop.handle(.cancelWindowElapsed)
        loop.handle(.sent(threadId: "chat", at: now))
        #expect(loop.handle(.replies([reply(1), reply(2)])).isEmpty)
        #expect(loop.state == .waiting(threadId: "chat"))
    }

    @Test(arguments: [true, false])
    func outstandingAnswerWaitsUntilFollowUpIsSent(duringCapture: Bool) {
        var loop = waiting()
        #expect(loop.handle(.hotkey) == [.startListening])
        #expect(loop.state == .listening(threadId: "chat"))
        if duringCapture { #expect(loop.handle(.replies([reply(1)])).isEmpty) }
        loop.handle(.captured(text: "Also", now: now))
        if !duringCapture { #expect(loop.handle(.replies([reply(1)])).isEmpty) }
        #expect(loop.handle(.cancelWindowElapsed) == [.send(text: "Also", threadId: "chat")])
        #expect(loop.handle(.sent(threadId: "chat", at: now.addingTimeInterval(2))) == [.speak(reply(1))])
        #expect(loop.handle(.replies([reply(1.5), reply(3)])).isEmpty)
        #expect(loop.handle(.speechFinished(messageId: reply(1).id)) == [.speak(reply(3))])
    }

    @Test func interruptStopsPlaybackBeforeListeningAndSkipsQueue() {
        var loop = waiting()
        loop.handle(.replies([reply(1), reply(2)]))
        #expect(loop.handle(.hotkey) == [.stopSpeaking, .startListening])
        #expect(loop.handle(.speechFinished(messageId: reply(1).id)).isEmpty)
        #expect(loop.state == .listening(threadId: "chat"))
        loop.handle(.captured(text: "Again", now: now))
        loop.handle(.cancelWindowElapsed)
        #expect(loop.handle(.sent(threadId: "chat", at: now)).isEmpty)
        #expect(loop.handle(.replies([reply(1), reply(2), reply(3)])) == [.speak(reply(3))])
    }

    @Test(arguments: [true, false])
    func silenceEndsFirstAndSubsequentTurns(first: Bool) {
        var loop = ConversationLoop()
        if first {
            loop.handle(.hotkey)
        } else {
            loop = waiting()
            loop.handle(.replies([reply(1)]))
            loop.handle(.speechFinished(messageId: reply(1).id))
        }
        #expect(loop.handle(.emptyTurn) == [.stopListening, .end(.idle)])
        #expect(loop.state == .ended(.idle))
    }

    @Test(arguments: [true, false])
    func cancellationAndFailureReleaseOnlyActiveAudio(cancel: Bool) {
        let event: ConversationLoop.Event = cancel ? .cancel : .failed("audio")
        let reason: ConversationLoop.EndReason = cancel ? .cancelled : .error("audio")
        var listening = ConversationLoop()
        listening.handle(.hotkey)
        var thinking = waiting()
        var speaking = waiting()
        speaking.handle(.replies([reply(1)]))
        #expect(listening.handle(event) == [.stopListening, .end(reason)])
        #expect(thinking.handle(event) == [.end(reason)])
        #expect(speaking.handle(event) == [.stopSpeaking, .end(reason)])
        #expect(speaking.state == .ended(reason))
        #expect(speaking.handle(.speechFinished(messageId: reply(1).id)).isEmpty)
    }
}
