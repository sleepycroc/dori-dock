import AppKit
import Carbon.HIToolbox

enum ComposerShortcut {
    case undo, redo, cut, copy, paste, selectAll, confirm, submit, alternateSubmit, newline

    static func match(_ event: NSEvent, composing: Bool, korean: @autoclosure () -> Bool = false) -> Self? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let code = Int(event.keyCode)
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            if composing {
                guard korean() else {
                    // AppKit otherwise appends the keypad's U+0003 after confirming.
                    return code == kVK_ANSI_KeypadEnter && flags == .shift ? .confirm : nil
                }
                if flags.isEmpty { return .submit }
            }
            if flags == .command { return .alternateSubmit }
            return flags == .shift ? .newline : nil
        }
        guard !composing else { return nil }
        guard flags == .command || flags == [.command, .shift] else { return nil }
        // Prefer the layout's letter, falling back to physical keys for non-Latin input.
        let letter = event.charactersIgnoringModifiers?.lowercased()
        let key: String?
        if let letter, letter.utf8.count == 1 {
            key = letter
        } else {
            key = [kVK_ANSI_Z: "z", kVK_ANSI_X: "x", kVK_ANSI_C: "c", kVK_ANSI_V: "v", kVK_ANSI_A: "a"][code]
        }
        if flags.contains(.shift) { return key == "z" ? .redo : nil }
        switch key {
        case "z": return .undo
        case "x": return .cut
        case "c": return .copy
        case "v": return .paste
        case "a": return .selectAll
        default: return nil
        }
    }
}

extension ComposerNSTextView {
    static func languages(for sourceID: String) -> [String] {
        let filter = [kTISPropertyInputSourceID as String: sourceID] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue(),
              let source = (list as NSArray as? [TISInputSource])?.first,
              let property = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return [] }
        return Unmanaged<NSArray>.fromOpaque(property).takeUnretainedValue() as? [String] ?? []
    }

    private var isKoreanInput: Bool {
        guard let id = keyboardSource(self), let primary = sourceLanguages(id).first else { return false }
        return primary == "ko" || primary.hasPrefix("ko-")
    }

    private var canUndoEdit: Bool { isEditable && !hasMarkedText() && editHistory.canUndo }
    private var canRedoEdit: Bool { isEditable && !hasMarkedText() && editHistory.canRedo }

    @objc func undo(_ sender: Any?) {
        if canUndoEdit { editHistory.undo() }
    }

    @objc func redo(_ sender: Any?) {
        if canRedoEdit { editHistory.redo() }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return canUndoEdit
        case #selector(redo(_:)): return canRedoEdit
        default: return super.validateMenuItem(item)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, performShortcut(event, keyEquivalent: true) else {
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    func performShortcut(_ event: NSEvent, keyEquivalent: Bool) -> Bool {
        let composing = hasMarkedText()
        guard isEditable,
              let shortcut = ComposerShortcut.match(event, composing: composing, korean: isKoreanInput),
              keyEquivalent || composing || shortcut == .newline else { return false }
        // Consume the key here rather than letting the IME forward another newline.
        if composing { unmarkText() }
        switch shortcut {
        case .undo: undo(nil)
        case .redo: redo(nil)
        case .cut: cut(nil)
        case .copy: copy(nil)
        case .paste: paste(nil)
        case .selectAll: selectAll(nil)
        case .confirm: break
        case .submit: doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .alternateSubmit: onCommandReturn?()
        case .newline: insertNewlineIgnoringFieldEditor(nil)
        }
        return true
    }
}
