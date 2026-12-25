import DoriDockCore
import Foundation
import Testing

struct ConversationTests {
    private func thread(_ id: String, _ status: ThreadStatus, at seconds: TimeInterval) -> DockThread {
        let date = Date(timeIntervalSince1970: seconds)
        return DockThread(id: id, status: status, createdAt: date, updatedAt: date)
    }

    @Test func switchingPersistsAndClearsThePreviousConversation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SettingsStore(paths: DockPaths(root: root), locations: ProfileLocations(homeDirectory: root.path))
        let first = DoriProfile(id: "one", name: "One", workingDirectory: "~", configPath: "~/one.json")
        let second = DoriProfile(id: "two", name: "Two", workingDirectory: "~", configPath: "~/two.json")
        var state = ConversationState()
        try state.reload(from: store)
        #expect(state.selectedProfile == nil)
        try store.save(DockSettings(profiles: [first, second]))
        try state.reload(from: store)
        #expect(state.selectedProfile == first)
        state.replaceThreads([thread("shared", .working, at: 1)])
        state.selectThread("shared")
        try state.reload(from: store)
        #expect(state.selectedThreadId == "shared")
        var renamed = first
        renamed.name = "Renamed"
        try store.save(DockSettings(profiles: [renamed, second]))
        try state.reload(from: store)
        #expect(state.selectedProfile == renamed)
        #expect(state.selectedThreadId == "shared")
        #expect(throws: SettingsValidationError.unknownProfile("missing")) {
            try state.select("missing", in: store)
        }
        #expect(state.selectedThreadId == "shared")
        try state.select("two", in: store)
        #expect(state.selectedProfile == second)
        #expect(try store.load().selectedProfileId == "two")
        #expect(state.threads.isEmpty)
        state.replaceThreads([thread("shared", .done, at: 2)])
        #expect(state.selectedThreadId == nil)
        try store.remove("two")
        try state.reload(from: store)
        #expect(state.selectedProfile == renamed)
        #expect(state.threads.isEmpty)
    }

    @Test func refreshOrdersByActivityWithoutRedirectingTheDraft() {
        var state = ConversationState()
        var first = thread("a", .waiting, at: 3)
        first.title = "Release"
        let second = thread("b", .working, at: 3)
        let old = thread("c", .done, at: 1)
        state.replaceThreads([old, second, first])
        #expect(state.threads.map(\.id) == ["a", "b", "c"])
        #expect(state.threads.map(\.displayTitle) == ["Release", "Thread b", "Thread c"])
        #expect(Set(state.threads.map(\.statusSymbol)).count == 3)
        state.selectThread("c")
        state.replaceThreads([first, thread("c", .working, at: 4)])
        #expect(state.threads.first?.id == "c")
        #expect(state.selectedThreadId == "c")
        state.replaceThreads([first])
        #expect(state.selectedThreadId == nil)
        state.selectThread("a")
        state.selectThread(nil)
        state.replaceThreads([second, first])
        #expect(state.selectedThreadId == nil)
    }

    @Test func searchMatchesTitlesIgnoringCaseAndBlankQueries() {
        var named = thread("a1", .done, at: 1)
        named.title = "Release Notes"
        let unnamed = thread("b2", .working, at: 2)
        #expect(named.matches("  release "))
        #expect(named.matches("NOTES"))
        #expect(!named.matches("build"))
        #expect(unnamed.matches("b2"))
        #expect(!unnamed.matches("a1"))
        #expect([named, unnamed].filter { $0.matches(" ") }.count == 2)
    }

    @Test func onlyReviewedTextIsSubmittedAndTheDraftStaysUntilCleared() {
        var draft = MessageDraft()
        draft.text = "original"
        #expect(draft.submission == nil)
        draft.review()
        draft.text = " \n "
        #expect(draft.submission == nil)
        draft.text = " edited "
        let submission = draft.submission
        #expect(submission?.text == "edited")
        #expect(submission?.source == .text)
        #expect(submission?.rawInput == "original")
        #expect(draft.reviewing)
        #expect(draft.text == " edited ")
        draft.cancel()
        #expect(draft.submission == nil)
        #expect(!draft.reviewing)
        #expect(draft.text.isEmpty)
    }

    @Test func switchingTargetsRetainsReviewAndKeepsNewThreadsSeparate() {
        var drafts = ConversationDrafts()
        drafts["one", "shared"].capture("original")
        drafts["one", "shared"].text = "edited"
        drafts["one", nil].text = "new conversation"
        drafts["one", "other"].text = "another reply"
        drafts["two", "shared"].text = "different Dori"
        #expect(drafts["two", nil].text.isEmpty)
        #expect(!drafts["two", "shared"].reviewing)
        #expect(drafts["one", "shared"].reviewing)
        #expect(drafts["one", "shared"].source == .voice)
        #expect(drafts["one", "shared"].rawInput == "original")
        #expect(drafts["one", "shared"].text == "edited")
        #expect(drafts["one", "shared"].submission?.rawInput == "original")
        #expect(drafts["one", "shared"].text == "edited")
        drafts["one", "shared"].cancel()
        #expect(drafts["one", "shared"].text.isEmpty)
        #expect(!drafts["one", "shared"].reviewing)
        drafts["one", "other"].cancel()
        #expect(drafts["one", "other"].text.isEmpty)
        #expect(drafts["one", nil].text == "new conversation")
        #expect(drafts["two", "shared"].text == "different Dori")
    }

    @Test func attachmentOnlyDraftSurvivesSwitchingUntilCleared() {
        var drafts = ConversationDrafts()
        let image = PendingAttachment.image(Data([1, 2, 3]))
        drafts["one", nil].attachments.append(image)
        #expect(!drafts["one", "other"].canSubmit)
        #expect(!drafts["two", nil].canSubmit)
        #expect(drafts["one", nil].canSubmit)
        drafts["one", nil].review()
        #expect(drafts["one", nil].submission?.attachments == [image])
        drafts["one", nil].cancel()
        #expect(!drafts["one", nil].canSubmit)
    }

    @Test func deletingFirstTokenKeepsTheSurvivingObjectAndDropsUnbackedMarkers() {
        var draft = MessageDraft()
        let first = PendingAttachment.image(Data([1]))
        let last = PendingAttachment.image(Data([2]))
        draft.reconcile("\u{FFFC}🙂\u{FFFC}") { $0 == 0 ? first : last }
        #expect(draft.attachments == [first, last])
        draft.reconcile("🙂\u{FFFC}\u{FFFC}") { $0 == 2 ? last : nil }
        #expect(draft.text == "🙂\u{FFFC}")
        #expect(draft.attachments == [last])
    }

    @Test func ordinaryEditsSkipTokenResolutionButDeletionAndUndoResolveAgain() {
        let item = PendingAttachment.image(Data([7]))
        var draft = MessageDraft()
        draft.reconcile("🙂\u{FFFC}", editedRange: NSRange(location: 0, length: 3)) { _ in item }
        #expect(draft.attachments == [item])
        draft.reconcile("a\u{FFFC}", editedRange: NSRange(location: 0, length: 1)) { _ in
            Issue.record("An ordinary text edit re-read an untouched token")
            return item
        }
        #expect(draft.text == "a\u{FFFC}")
        #expect(draft.attachments == [item])
        draft.reconcile("a", editedRange: NSRange(location: 1, length: 0)) { _ in nil }
        #expect(draft.attachments.isEmpty)
        draft.reconcile("a\u{FFFC}", editedRange: NSRange(location: 1, length: 1)) { _ in item }
        #expect(draft.attachments == [item])
    }

    @Test func inlineTokenAloneSubmitsUntilDeleted() {
        var draft = MessageDraft()
        let item = PendingAttachment.image(Data([3]))
        draft.reconcile("\u{FFFC}") { _ in item }
        draft.review()
        #expect(draft.submission?.text == "\u{FFFC}")
        #expect(draft.submission?.attachments == [item])
        draft.reconcile("") { _ in nil }
        #expect(!draft.canSubmit)
        #expect(!draft.reviewing)
    }

    @Test func removingLastAttachmentAfterReviewAllowsFreshDictation() {
        var drafts = ConversationDrafts()
        drafts["one", nil].attachments = [.image(Data([1]))]
        drafts["one", nil].review()
        #expect(drafts["one", nil].reviewing)

        drafts["one", nil].attachments.remove(at: 0)
        #expect(!drafts["one", nil].reviewing)
        drafts["one", nil].capture("hello")
        let draft = drafts["one", nil]
        #expect(draft.text == "hello")
        #expect(draft.reviewing)
        #expect(draft.source == .voice)
        #expect(draft.submission?.rawInput == "hello")
    }

    @Test func clearingTextEndsVoiceReviewOnlyWhenAttachmentsAreGone() {
        var draft = MessageDraft()
        draft.capture("original")
        draft.attachments = [.image(Data([1]))]
        draft.text = ""
        #expect(draft.reviewing)
        draft.attachments.removeAll()
        #expect(!draft.reviewing)
        #expect(draft.source == .text)
        draft.capture("next")
        draft.text = ""
        #expect(!draft.reviewing)
        #expect(draft.rawInput == nil)
    }

    @Test func messageModeStaysWithItsDraftUntilTheDraftIsCleared() {
        var drafts = ConversationDrafts()
        drafts["one", nil].mode = .followUp
        drafts["one", "t"].text = "reply"
        #expect(drafts["one", nil].mode == .followUp)
        #expect(drafts["one", "t"].mode == nil)
        #expect(drafts["two", nil].mode == nil)
        drafts["one", nil].text = "ship it"
        drafts["one", nil].review()
        #expect(drafts["one", nil].submission?.text == "ship it")
        #expect(drafts["one", nil].mode == .followUp)
        drafts["one", nil].cancel()
        #expect(drafts["one", nil].mode == nil)
        #expect(drafts["one", nil].text.isEmpty)
    }

    @Test func voiceSharesTheDraftAndCancelDiscardsIt() {
        var draft = MessageDraft()
        draft.text = "Check"
        draft.capture("the build")
        #expect(draft.text == "Check the build")
        draft.text = "Check the tests"
        let submission = draft.submission
        #expect(submission?.text == "Check the tests")
        #expect(submission?.source == .voice)
        #expect(submission?.rawInput == "Check the build")
        draft.cancel()
        draft.capture("discard")
        draft.cancel()
        #expect(draft.submission == nil)
        #expect(draft.text.isEmpty)
        #expect(draft.source == .text)
        #expect(draft.rawInput == nil)
    }
}
