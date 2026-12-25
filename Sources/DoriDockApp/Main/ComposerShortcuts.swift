import AppKit
import Carbon.HIToolbox

enum ComposerShortcut {
    case undo, redo, cut, copy, paste, selectAll, alternateSubmit, newline

    static func match(_ event: NSEvent, composing: Bool) -> Self? {
        guard !composing else { return nil }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let editingFlags = flags.subtracting(.capsLock)
        let code = Int(event.keyCode)
        if code == kVK_Return || code == kVK_ANSI_KeypadEnter {
            if flags == .command { return .alternateSubmit }
            return editingFlags == .shift ? .newline : nil
        }
        guard editingFlags == .command || editingFlags == [.command, .shift] else { return nil }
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
        guard window?.firstResponder === self, isEditable,
              let shortcut = ComposerShortcut.match(event, composing: hasMarkedText()) else {
            return super.performKeyEquivalent(with: event)
        }
        switch shortcut {
        case .undo: undo(nil)
        case .redo: redo(nil)
        case .cut: cut(nil)
        case .copy: copy(nil)
        case .paste: paste(nil)
        case .selectAll: selectAll(nil)
        case .alternateSubmit: onCommandReturn?()
        case .newline: insertNewlineIgnoringFieldEditor(nil)
        }
        return true
    }
}
