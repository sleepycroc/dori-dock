import AppKit
import Carbon.HIToolbox
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

private struct KoreanKey: Sendable {
    let code: Int
    let source: String

    static let cases = ["com.apple.inputmethod.Korean.2SetKorean", "com.example.inputmethod.korean"].flatMap { id in
        [kVK_Return, kVK_ANSI_KeypadEnter].map { KoreanKey(code: $0, source: id) }
    }
}

@MainActor
struct ComposerShortcutTests {
    private let window: NSWindow
    private let view: ComposerNSTextView
    private let coordinator: ComposerTextView.Coordinator

    init() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80),
                          styleMask: .borderless, backing: .buffered, defer: true)
        let scroll = ComposerScrollView()
        window.contentView = scroll
        view = scroll.textView
        coordinator = Self.composer(onSubmit: { Issue.record("Unexpected send") }).makeCoordinator()
        view.delegate = coordinator
        view.onCommandReturn = { Issue.record("Unexpected alternate send") }
        window.makeFirstResponder(view)
    }

    private static func composer(onSubmit: @escaping () -> Void) -> ComposerTextView {
        var draft = MessageDraft()
        return ComposerTextView(
            draft: Binding(get: { draft }, set: { draft = $0 }), focused: .constant(false),
            editor: ComposerEditor(), maxLines: 4, enabled: true,
            onSubmit: onSubmit, onAlternateSubmit: { Issue.record("Unexpected alternate send") },
            onError: { Issue.record(Comment(rawValue: $0)) }, onExpand: { _ in }
        )
    }

    private func key(_ code: Int, _ characters: String, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                     timestamp: 0, windowNumber: 0, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)))
    }

    @Test func commandZUndoesAndShiftCommandZRedoesText() throws {
        view.insertText("hello", replacementRange: view.selectedRange())
        let undo = try key(kVK_ANSI_Z, "ㅋ", .command)
        let redo = try key(kVK_ANSI_Z, "ㅋ", [.command, .shift])
        #expect(view.performKeyEquivalent(with: undo))
        #expect(coordinator.parent.draft.text == "")
        #expect(view.performKeyEquivalent(with: redo))
        #expect(coordinator.parent.draft.text == "hello")
    }

    @Test(arguments: ["", "replacement"])
    func menuHistoryRestoresAndRemovesToken(replacement: String) throws {
        let item = PendingAttachment.file(FileManager.default.temporaryDirectory.appendingPathComponent("file.txt"))
        view.insertAttachments([item])
        view.editHistory.removeAllActions()
        view.selectAll(nil)
        if replacement.isEmpty {
            view.deleteBackward(nil)
        } else {
            view.insertText(replacement, replacementRange: view.selectedRange())
        }
        #expect(coordinator.parent.draft.attachments.isEmpty)
        try #require(view.tryToPerform(NSSelectorFromString("undo:"), with: nil))
        #expect(coordinator.parent.draft.text == MessageDraft.marker)
        #expect(coordinator.parent.draft.attachments == [item])
        try #require(view.tryToPerform(NSSelectorFromString("redo:"), with: nil))
        #expect(coordinator.parent.draft.text == replacement)
        #expect(coordinator.parent.draft.attachments.isEmpty)
    }

    private func returnKey(_ code: Int, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
        if code == kVK_ANSI_KeypadEnter { return try key(code, "\u{03}", flags.union(.numericPad)) }
        return try key(code, "\r", flags)
    }

    @Test(arguments: [kVK_Return, kVK_ANSI_KeypadEnter])
    func shiftReturnInsertsNewlineWithoutSending(code: Int) throws {
        view.keyDown(with: try returnKey(code, .shift))
        #expect(coordinator.parent.draft.text == "\n")
    }

    @Test(arguments: [kVK_Return, kVK_ANSI_KeypadEnter])
    func returnSendsNormally(code: Int) throws {
        var sends = 0
        coordinator.parent = Self.composer(onSubmit: { sends += 1 })
        view.keyDown(with: try returnKey(code, []))
        #expect(sends == 1)
        #expect(view.string.isEmpty)
    }

    @Test(arguments: [kVK_Return, kVK_ANSI_KeypadEnter])
    func commandReturnUsesAlternateSend(code: Int) throws {
        var sent = false
        view.onCommandReturn = { sent = true }
        let event = try returnKey(code, .command)
        #expect(view.performKeyEquivalent(with: event))
        #expect(sent)
    }

    private func compose(_ text: String, source: String, languages: [String]) throws {
        view.keyboardSource = { _ in source }
        view.sourceLanguages = { $0 == source ? languages : [] }
        view.setMarkedText(text, selectedRange: NSRange(location: 1, length: 0),
                           replacementRange: view.selectedRange())
        try #require(view.hasMarkedText())
    }

    @Test(arguments: KoreanKey.cases)
    private func koreanReturnSendsCommittedDraftOnce(key: KoreanKey) throws {
        var sent: [String] = []
        coordinator.parent = Self.composer { [weak coordinator, weak view] in
            #expect(view?.hasMarkedText() == false)
            if let coordinator { sent.append(coordinator.parent.draft.text) }
        }
        try compose("한", source: key.source, languages: ["ko"])
        view.keyDown(with: try returnKey(key.code, []))
        #expect(sent == ["한"])
    }

    @Test(arguments: KoreanKey.cases)
    private func koreanShiftReturnCommitsAndInsertsOneNewline(key: KoreanKey) throws {
        try compose("한", source: key.source, languages: ["ko"])
        view.keyDown(with: try returnKey(key.code, .shift))
        #expect(!view.hasMarkedText())
        #expect(coordinator.parent.draft.text == "한\n")
        #expect(view.string == "한\n")
    }

    @Test(arguments: KoreanKey.cases, [false, true])
    private func koreanCommandReturnSendsCommittedDraftOnce(key: KoreanKey, equivalent: Bool) throws {
        var sent: [String] = []
        view.onCommandReturn = { [weak view, coordinator] in
            #expect(view?.hasMarkedText() == false)
            sent.append(coordinator.parent.draft.text)
        }
        try compose("한", source: key.source, languages: ["ko"])
        let event = try returnKey(key.code, .command)
        if equivalent {
            #expect(view.performKeyEquivalent(with: event))
        } else {
            view.keyDown(with: event)
        }
        #expect(sent == ["한"])
    }

    @Test(arguments: [kVK_Return, kVK_ANSI_KeypadEnter], [NSEvent.ModifierFlags(), .shift])
    func composingReturnDoesNotSend(code: Int, flags: NSEvent.ModifierFlags) throws {
        try compose("あ", source: "com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese", languages: ["ja"])
        view.keyDown(with: try returnKey(code, flags))
        #expect(!view.hasMarkedText())
        #expect(view.string == "あ")
    }

    @Test func secondaryKoreanLanguageDoesNotTriggerSend() throws {
        try compose("中", source: "com.example.inputmethod.multilingual", languages: ["zh-Hans", "ko"])
        view.keyDown(with: try returnKey(kVK_Return, []))
        #expect(!view.hasMarkedText())
        #expect(view.string == "中")
    }

    @Test func installedAppleKoreanModeReportsKorean() {
        let id = "com.apple.inputmethod.Korean.2SetKorean"
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let modes = TISCreateInputSourceList(filter, true)?.takeRetainedValue(),
              CFArrayGetCount(modes) > 0 else { return }
        #expect(view.sourceLanguages(id).first == "ko")
    }

    @Test(arguments: [NSEvent.ModifierFlags.command, [.command, .capsLock, .numericPad, .function]])
    func editingShortcutsRespectInputSourceAndComposition(flags: NSEvent.ModifierFlags) throws {
        let cases: [(Int, String, ComposerShortcut)] = [
            (kVK_ANSI_X, "ㅌ", .cut), (kVK_ANSI_C, "ㅊ", .copy),
            (kVK_ANSI_V, "ㅍ", .paste), (kVK_ANSI_A, "ㅁ", .selectAll),
            (kVK_ANSI_Y, "z", .undo), (kVK_Return, "\r", .alternateSubmit)
        ]
        for (code, character, action) in cases {
            let event = try key(code, character, flags)
            #expect(ComposerShortcut.match(event, composing: false) == action)
            #expect(ComposerShortcut.match(event, composing: true) == nil)
        }
    }

    @Test(arguments: [NSEvent.ModifierFlags.option, .command])
    func navigationAndDeletionStayNative(flags: NSEvent.ModifierFlags) throws {
        for code in [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Delete] {
            let event = try key(code, "", flags)
            #expect(ComposerShortcut.match(event, composing: false) == nil)
        }
    }

    @Test(arguments: [false, true])
    func loadingClearedDraftDisablesBothMenuActions(undoBeforeClearing: Bool) {
        let undo = NSMenuItem(title: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
        view.insertText("first", replacementRange: view.selectedRange())
        #expect(view.validateMenuItem(undo))
        #expect(!view.validateMenuItem(redo))
        if undoBeforeClearing {
            view.undo(nil)
            #expect(view.validateMenuItem(redo))
        }
        coordinator.load(MessageDraft(), into: view)
        #expect(!view.validateMenuItem(undo))
        #expect(!view.validateMenuItem(redo))
        view.undo(nil)
        view.redo(nil)
        #expect(view.string.isEmpty)
    }
}
