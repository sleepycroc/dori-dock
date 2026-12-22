import Foundation
import Testing
@testable import DoriDockCore

struct PanelTests {
    private let profile = DoriProfile(id: "blue", name: "Blue", workingDirectory: ".")
    private let date = Date(timeIntervalSince1970: 100)

    private func message(_ text: String, role: MessageRole = .dori, thread: String = "recent") -> DockMessage {
        DockMessage(id: text, threadId: thread, role: role, text: text, source: .cli, createdAt: date)
    }

    private func panel(_ messages: [DockMessage]) -> PanelState {
        let thread = DockThread(id: "recent", createdAt: date, updatedAt: date)
        return PanelState(profile: profile, pill: nil, latest: thread, messages: messages)
    }

    @Test func previewDoesNotClearFinishedMark() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = try ThreadService(profile: profile, paths: DockPaths(root: root))
        try service.send(text: "Still running", source: .voice)
        try service.done(threadId: "recent", text: "Complete")
        func snapshot() throws -> PanelState {
            try PanelState(profile: profile, pill: service.pillState(), latest: service.store.thread(id: "recent"),
                           messages: service.store.messages(threadId: "recent"))
        }
        let first = try snapshot()
        #expect(first.name == "Blue")
        #expect(first.runningCount == 1)
        #expect(first.answer == "Complete")
        #expect(try snapshot().showsFinish)
        let target = try #require(first.openTarget)
        #expect(target.profileId == profile.id)
        try service.markSeen(threadId: target.threadId)
        #expect(try !snapshot().showsFinish)
    }

    @Test func pillOpensLatestThreadEvenBeforeAnAnswer() {
        let waiting = panel([message("Other", thread: "older")])
        #expect(waiting.openTarget?.threadId == "recent")
        let empty = PanelState(profile: profile, pill: nil, latest: nil, messages: [])
        #expect(empty.openTarget == nil)
    }

    @Test func hotkeyRetriesFailuresButProtectsFinalizingAndCapturedSpeech() {
        #expect(PanelCapture.hotkeyAction(for: nil, stopping: false) == .start)
        #expect(PanelCapture.hotkeyAction(for: .listening("Hi"), stopping: false) == .stop)
        #expect(PanelCapture.hotkeyAction(for: .listening("Hi"), stopping: true) == .ignore)
        for stopping in [false, true] {
            #expect(PanelCapture.hotkeyAction(for: .failed(.recognitionFailed), stopping: stopping) == .start)
            #expect(PanelCapture.hotkeyAction(for: .captured("Hi"), stopping: stopping) == .ignore)
        }
    }

    @Test func failuresPointToTheRelevantRecoveryStep() {
        typealias Failure = ListeningSession.Failure
        #expect(Failure.permissionDenied.panelMessage.contains("Privacy & Security"))
        #expect(Failure.audioInputUnavailable.panelMessage.contains("Sound"))
        #expect(Failure.recognizerUnavailable.panelMessage.contains("language"))
        #expect(Failure.recognitionFailed.panelMessage.contains("hotkey"))
        #expect(Failure.serverFailed("Unknown model").panelMessage.contains("Unknown model"))
    }

    @Test func previewUsesOnlyLatestDoriReplyInMostRecentThread() {
        let text = String(repeating: "🌊", count: 170)
        let state = panel([message("Old"), message(text), message("Report", role: .lane),
                           message("Another thread", thread: "other")])
        #expect(state.answer == String(repeating: "🌊", count: 159) + "…")
        #expect(panel([message("Question", role: .owner)]).answer == nil)
    }

    @Test func onlyDictatingIntoAnOpenChatContinuesItsThread() {
        let state = panel([message("Answer")])
        let reply = PanelCapture(profile: profile, panel: state, replyTo: "older")
        let fresh = PanelCapture(profile: profile, panel: state, replyTo: nil)
        #expect(reply.action(for: .listening("Yes"), confirmed: true) == nil)
        #expect(reply.action(for: .captured("Yes"), confirmed: false) == .review)
        #expect(reply.action(for: .cancelled, confirmed: true) == nil)
        #expect(reply.action(for: .captured("Yes"), confirmed: true) == .send("Yes", threadId: "older"))
        #expect(reply.action(for: .captured("details"), confirmed: false) == .open("older"))
        #expect(fresh.action(for: .captured("Yes"), confirmed: true) == .send("Yes", threadId: nil))
    }

    @Test func onlyExactFinalCommandsOpenDetails() {
        let capture = PanelCapture(profile: profile, panel: panel([]), replyTo: nil)
        #expect(capture.action(for: .listening("details"), confirmed: false) == nil)
        for command in ["details", " Details\n", "자세히"] {
            #expect(capture.action(for: .captured(command), confirmed: false) == .open("recent"))
        }
        for text in ["more details", "details!", "자세히 설명"] {
            #expect(capture.action(for: .captured(text), confirmed: false) == .review)
        }
        let empty = PanelState(profile: profile, pill: nil, latest: nil, messages: [])
        let missing = PanelCapture(profile: profile, panel: empty, replyTo: nil)
        #expect(missing.action(for: .captured("details"), confirmed: true) == .noThread)
    }
}
