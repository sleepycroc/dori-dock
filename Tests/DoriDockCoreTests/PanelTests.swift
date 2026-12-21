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
        try service.markSeen(threadId: "recent")
        #expect(try !snapshot().showsFinish)
    }

    @Test func previewUsesOnlyLatestDoriReplyInMostRecentThread() {
        let text = String(repeating: "🌊", count: 170)
        let state = panel([message("Old"), message(text), message("Report", role: .lane),
                           message("Another thread", thread: "other")])
        #expect(state.answer == String(repeating: "🌊", count: 159) + "…")
        #expect(panel([message("Question", role: .owner)]).answer == nil)
    }

    @Test func onlyDictatingFromVisibleAnswerContinuesThread() {
        let state = panel([message("Answer")])
        let reply = PanelCapture(profile: profile, panel: state, expanded: true)
        let fresh = PanelCapture(profile: profile, panel: state, expanded: false)
        let waiting = PanelCapture(profile: profile, panel: panel([]), expanded: true)
        #expect(reply.action(for: .listening("Yes"), confirmed: true) == nil)
        #expect(reply.action(for: .captured("Yes"), confirmed: false) == .review)
        #expect(reply.action(for: .cancelled, confirmed: true) == nil)
        #expect(reply.action(for: .captured("Yes"), confirmed: true) == .send("Yes", threadId: "recent"))
        for capture in [fresh, waiting] {
            #expect(capture.action(for: .captured("Yes"), confirmed: true) == .send("Yes", threadId: nil))
        }
    }

    @Test func onlyExactFinalCommandsOpenDetails() {
        let capture = PanelCapture(profile: profile, panel: panel([]), expanded: false)
        #expect(capture.action(for: .listening("details"), confirmed: false) == nil)
        for command in ["details", " Details\n", "자세히"] {
            #expect(capture.action(for: .captured(command), confirmed: false) == .open("recent"))
        }
        for text in ["more details", "details!", "자세히 설명"] {
            #expect(capture.action(for: .captured(text), confirmed: false) == .review)
        }
        let empty = PanelState(profile: profile, pill: nil, latest: nil, messages: [])
        let missing = PanelCapture(profile: profile, panel: empty, expanded: false)
        #expect(missing.action(for: .captured("details"), confirmed: true) == .noThread)
    }
}
