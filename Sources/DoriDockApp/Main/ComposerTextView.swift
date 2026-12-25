import AppKit
import Carbon.HIToolbox
import DoriDockCore
import SwiftUI

/// A vertically growing SwiftUI text field lays out its whole text on every keystroke and stalls
/// after a long paste. This editor lays out non-contiguously and measures only up to `maxLines`.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let maxLines: Int
    let enabled: Bool
    let onSubmit: () -> Void
    let onAlternateSubmit: () -> Void
    let onAttach: ([PendingAttachment]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> ComposerScrollView {
        let scrollView = ComposerScrollView()
        let textView = scrollView.textView
        textView.delegate = context.coordinator
        textView.onAttach = { [weak coordinator = context.coordinator] items in
            coordinator?.parent.onAttach(items)
        }
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.focusChanged(focused)
        }
        textView.onCommandReturn = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onAlternateSubmit()
        }
        textView.string = text
        context.coordinator.lastText = text
        return scrollView
    }

    func updateNSView(_ scrollView: ComposerScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let textView = scrollView.textView
        scrollView.maxLines = maxLines
        // The text normally comes back unchanged from our own edit; comparing equal storage is cheap.
        if text != coordinator.lastText {
            textView.string = text
            coordinator.lastText = text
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
        var enabled = true
        var appliedFocus = false

        init(_ parent: ComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let value = textView.string
            lastText = value
            parent.text = value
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
    var onAttach: (([PendingAttachment]) -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onCommandReturn: (() -> Void)?
    private var pendingFocus = false

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .png, .tiff] + super.readablePasteboardTypes
    }

    override func paste(_ sender: Any?) {
        guard isEditable else { return }
        let items = ComposerPasteboard.attachments(from: .general)
        if items.isEmpty {
            super.paste(sender)
        } else {
            onAttach?(items)
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let board = sender.draggingPasteboard
        if isEditable, board.availableType(from: [.fileURL]) != nil {
            let items = ComposerPasteboard.attachments(from: board)
            guard !items.isEmpty else { return false }
            onAttach?(items)
            return true
        }
        return super.performDragOperation(sender)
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
