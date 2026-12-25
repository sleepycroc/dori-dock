import AppKit
import Carbon.HIToolbox
import DoriDockCore
import SwiftUI

/// A vertically growing SwiftUI text field lays out its whole text on every keystroke and stalls
/// after a long paste. This editor lays out non-contiguously and measures only up to `maxLines`.
struct ComposerTextView: NSViewRepresentable {
    @Binding var draft: MessageDraft
    @Binding var focused: Bool
    let editor: ComposerEditor
    let maxLines: Int
    let enabled: Bool
    let onSubmit: () -> Void
    let onAlternateSubmit: () -> Void
    let onError: (String) -> Void
    let onExpand: (ComposerAttachment) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> ComposerScrollView {
        let scrollView = ComposerScrollView()
        let textView = scrollView.textView
        textView.delegate = context.coordinator
        editor.view = textView
        textView.preview.expand = { [weak coordinator = context.coordinator] token in
            coordinator?.parent.onExpand(token)
        }
        textView.onError = { [weak coordinator = context.coordinator] message in
            coordinator?.parent.onError(message)
        }
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.focusChanged(focused)
        }
        textView.onCommandReturn = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onAlternateSubmit()
        }
        return scrollView
    }

    func updateNSView(_ scrollView: ComposerScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let textView = scrollView.textView
        scrollView.maxLines = maxLines
        // The text normally comes back unchanged from our own edit; comparing equal storage is cheap.
        if draft.text != coordinator.lastText || draft.attachments != coordinator.lastAttachments {
            textView.load(draft)
            coordinator.lastText = draft.text
            coordinator.lastAttachments = draft.attachments
            scrollView.invalidateIntrinsicContentSize()
        }
        if enabled != coordinator.enabled {
            // Recoloring touches every character, so only do it when the state flips.
            coordinator.enabled = enabled
            textView.isEditable = enabled
            textView.isSelectable = enabled
            textView.textColor = enabled ? .textColor : .secondaryLabelColor
        }
        // Act on focus requests, not on every update, so a pending focus change cannot pull focus back.
        if focused != coordinator.appliedFocus {
            coordinator.appliedFocus = focused
            if focused { textView.requestFocus() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView
        var lastText = ""
        var lastAttachments: [PendingAttachment] = []
        var enabled = true
        var appliedFocus = false

        init(_ parent: ComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? ComposerNSTextView else { return }
            var draft = parent.draft
            textView.readEdit(into: &draft)
            lastText = textView.string
            lastAttachments = draft.attachments
            parent.draft = draft
            textView.enclosingScrollView?.invalidateIntrinsicContentSize()
        }

        func focusChanged(_ focused: Bool) {
            appliedFocus = focused
            // AppKit can change the first responder while SwiftUI is updating views.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.parent.focused != focused else { return }
                self.parent.focused = focused
            }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // Return while an input method is composing belongs to the input method.
                if !textView.hasMarkedText() { parent.onSubmit() }
                return true
            case #selector(NSResponder.insertTab(_:)):
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Let Esc reach the surrounding view (for example to collapse the panel).
                textView.nextResponder?.tryToPerform(selector, with: nil)
                return true
            default:
                return false
            }
        }
    }
}

final class ComposerScrollView: NSScrollView {
    let textView: ComposerNSTextView
    var maxLines = 8 {
        didSet { if maxLines != oldValue { invalidateIntrinsicContentSize() } }
    }

    init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        textView = ComposerNSTextView(frame: .zero, textContainer: container)
        super.init(frame: .zero)

        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textColor = .textColor
        textView.textContainerInset = .zero
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        documentView = textView
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var intrinsicContentSize: NSSize {
        guard let layoutManager = textView.layoutManager, let container = textView.textContainer,
              let font = textView.font else {
            return super.intrinsicContentSize
        }
        let lineHeight = layoutManager.defaultLineHeight(for: font)
        let maxHeight = lineHeight * CGFloat(maxLines)
        // Lay out only as far as the tallest height the editor can show.
        layoutManager.ensureLayout(forBoundingRect: NSRect(x: 0, y: 0, width: container.size.width, height: maxHeight),
                                   in: container)
        let used = layoutManager.usedRect(for: container).height
        let height = min(max(used, lineHeight), maxHeight) + textView.textContainerInset.height * 2
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(height))
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { invalidateIntrinsicContentSize() }
    }
}

final class ComposerNSTextView: NSTextView {
    let preview = ComposerPreview()
    private var tokenTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tokenTracking { removeTrackingArea(tokenTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self)
        addTrackingArea(area)
        tokenTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        preview.hover(token(at: event), in: self)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === tokenTracking { preview.leave() }
    }

    override func mouseDown(with event: NSEvent) {
        preview.close()
        if !event.modifierFlags.contains(.shift), let hit = token(at: event) {
            NSWorkspace.shared.open(hit.token.url)
        } else {
            super.mouseDown(with: event)
        }
    }

    var onError: ((String) -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onCommandReturn: (() -> Void)?
    private var pendingFocus = false

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL] + super.readablePasteboardTypes + [.png, .tiff]
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        guard !insertAttachments(from: .general) else { return }
        if let text = NSPasteboard.general.string(forType: .string), text.contains(MessageDraft.marker) {
            let plain = text.replacingOccurrences(of: MessageDraft.marker, with: "")
            if !plain.isEmpty { insertText(plain, replacementRange: selectedRange()) }
        } else {
            super.paste(sender)
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard isEditable else { return false }
        return insertAttachments(from: sender.draggingPasteboard) || super.performDragOperation(sender)
    }

    /// Command-Return arrives as a key equivalent, before the text system sees it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let returnKeys: Set<UInt16> = [UInt16(kVK_Return), UInt16(kVK_ANSI_KeypadEnter)]
        guard returnKeys.contains(event.keyCode),
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              window?.firstResponder === self, isEditable, !hasMarkedText() else {
            return super.performKeyEquivalent(with: event)
        }
        onCommandReturn?()
        return true
    }

    func requestFocus() {
        if let window {
            window.makeFirstResponder(self)
        } else {
            pendingFocus = true
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { preview.close() }
        if pendingFocus, let window {
            pendingFocus = false
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocusChange?(false) }
        return accepted
    }
}
