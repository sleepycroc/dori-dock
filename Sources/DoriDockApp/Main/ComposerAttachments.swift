import AppKit
import DoriDockCore

@MainActor
final class ComposerEditor {
    weak var view: ComposerNSTextView?
}

final class ComposerAttachment: NSTextAttachment, Identifiable {
    let item: PendingAttachment
    let url: URL
    let kind: AttachmentKind
    private var label = ""

    init?(_ item: PendingAttachment) {
        guard let url = item.fileURL else { return nil }
        self.item = item
        self.url = url
        kind = AttachmentKind(path: url.path)
        super.init(data: nil, ofType: nil)
    }

    required init?(coder: NSCoder) { nil }

    @MainActor
    func update(_ reference: FileReference) -> Bool {
        guard label != reference.token else { return false }
        label = reference.token
        let cell = TokenCell(textCell: label)
        cell.attributedStringValue = NSAttributedString(string: label, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ])
        attachmentCell = cell
        bounds = NSRect(origin: cell.cellBaselineOffset(), size: cell.cellSize)
        return true
    }
}

private final class TokenCell: NSTextAttachmentCell {
    override var cellSize: NSSize { attributedStringValue.size() }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        attributedStringValue.draw(at: cellFrame.origin)
    }

    override func cellBaselineOffset() -> NSPoint {
        NSPoint(x: 0, y: NSFont.systemFont(ofSize: NSFont.systemFontSize).descender)
    }
}

// Several storage changes can precede one textDidChange (for example a grouped undo).
// Only a single change has a range in both the previous and the current draft.
final class ComposerEdits: NSObject, NSTextStorageDelegate {
    private var count = 0
    private var range: NSRange?

    func textStorage(_ storage: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters) else { return }
        count += 1
        range = storage.editedRange
    }

    func consume() -> NSRange? {
        defer { count = 0 }
        return count == 1 ? range : nil
    }
}

extension ComposerTextView.Coordinator {
    func load(_ draft: MessageDraft, into view: ComposerNSTextView) {
        view.load(draft)
        lastText = draft.text
        lastAttachments = draft.attachments
    }
}

extension ComposerNSTextView {
    func insertFiles(_ urls: [URL]) {
        insertAttachments(urls.map(PendingAttachment.file))
    }

    func insertAttachments(_ items: [PendingAttachment]) {
        guard let storage = textStorage, !items.isEmpty else { return }
        let range = selectedRange()
        let markers = String(repeating: MessageDraft.marker, count: items.count)
        let tokens = NSMutableAttributedString(string: markers, attributes: typingAttributes)
        for (index, item) in items.enumerated() {
            guard let token = ComposerAttachment(item) else { return }
            tokens.addAttribute(.attachment, value: token, range: NSRange(location: index, length: 1))
        }
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: tokens.string) else { return }
        storage.replaceCharacters(in: range, with: tokens)
        let cursor = NSRange(location: range.location + tokens.length, length: 0)
        setSelectedRange(cursor)
        didChangeText()
        breakUndoCoalescing()
        requestFocus()
        scrollRangeToVisible(cursor)
    }

    fileprivate func load(_ draft: MessageDraft) {
        preview.close()
        guard let storage = textStorage else { return }
        breakUndoCoalescing()
        editHistory.removeAllActions()
        let content = NSMutableAttributedString(string: draft.text, attributes: typingAttributes)
        var numbering = FileReference.Numbering()
        var start = 0
        let text = draft.text as NSString
        for item in draft.attachments {
            let range = text.range(of: MessageDraft.marker, options: .literal,
                                   range: NSRange(location: start, length: text.length - start))
            guard range.location != NSNotFound else { break }
            start = NSMaxRange(range)
            guard let token = ComposerAttachment(item) else { continue }
            _ = token.update(numbering.next(path: token.url.path))
            content.addAttribute(.attachment, value: token, range: range)
        }
        storage.setAttributedString(content)
        _ = edits.consume()
        preview.hasTokens = !draft.attachments.isEmpty
        setSelectedRange(NSRange(location: content.length, length: 0))
    }

    func readEdit(_ value: String, into draft: inout MessageDraft) {
        preview.close()
        guard let storage = textStorage else { return }
        var numbering = FileReference.Numbering()
        draft.reconcile(value, editedRange: edits.consume()) { offset in
            guard let token = storage.attribute(.attachment, at: offset, effectiveRange: nil) as? ComposerAttachment
            else { return nil }
            if token.update(numbering.next(path: token.url.path)) {
                let range = NSRange(location: offset, length: 1)
                layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
                layoutManager?.invalidateDisplay(forCharacterRange: range)
            }
            return token.item
        }
        preview.hasTokens = !draft.attachments.isEmpty
    }
}
