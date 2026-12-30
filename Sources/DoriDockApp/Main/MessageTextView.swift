import AppKit
import DoriDockCore
import SwiftUI

/// The text of one message in a single view, so a drag selects across words and paragraphs, and the whole bubble,
/// padding included, takes the mouse. SwiftUI draws the bubble behind it.
struct MessageTextView: View {
    let message: DockMessage
    var inset = NSSize.zero

    var body: some View {
        // A layout sizes the bubble from the text and the view draws over it. A lazy stack keeps rows that a
        // platform view sizes laid out for less long, and the history's landing depends on the rows it keeps.
        Bubble(message: message, inset: inset) { Color.clear }
            .overlay { Canvas(message: message, inset: inset) }
    }

    private struct Bubble: Layout {
        let message: DockMessage
        let inset: NSSize

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            MainActor.assumeIsolated {
                MessageText.measured(message).size(proposal: proposal, inset: inset)
            }
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
        }
    }

    private struct Canvas: NSViewRepresentable {
        let message: DockMessage
        let inset: NSSize
        @Environment(\.historySelection) private var selection

        func makeNSView(context: Context) -> MessageTextNSView {
            MessageTextNSView()
        }

        func updateNSView(_ view: MessageTextNSView, context: Context) {
            view.show(MessageText.attributed(for: message), of: message.id, inset: inset,
                      onAccent: message.role == .owner, selection: selection)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView view: MessageTextNSView, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions()
        }
    }
}

/// A message's text laid out with TextKit for one width at a time.
@MainActor
final class LaidOutText {
    let textStorage = NSTextStorage()
    let layoutManager = NSLayoutManager()
    let textContainer = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
    /// Layout passes run for a new container width, which bounds the layout work in tests.
    private(set) var layoutPasses = 0
    private var laidOut: (width: CGFloat, used: NSSize)?
    private var sizes: [CGFloat: CGSize] = [:]

    init(_ text: NSAttributedString = NSAttributedString()) {
        layoutManager.backgroundLayoutEnabled = false
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        textStorage.setAttributedString(text)
    }

    func set(_ text: NSAttributedString) {
        textStorage.setAttributedString(text)
        laidOut = nil
        sizes = [:]
    }

    /// Lays the text out for `width`. Text keeps its line breaks at any width between its widest line and the width
    /// it was laid out for, so the layout is reused there.
    @discardableResult
    func layOut(width: CGFloat) -> NSSize {
        if let laidOut, width <= laidOut.width, width >= laidOut.used.width { return laidOut.used }
        textContainer.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        // The used rect of the container spans its width; the widest line is what the text needs.
        var widest: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: textContainer)) {
            _, used, _, _, _ in widest = max(widest, used.maxX)
        }
        let used = NSSize(width: widest, height: layoutManager.usedRect(for: textContainer).height)
        laidOut = (width, used)
        layoutPasses += 1
        return used
    }

    /// The size of the text plus `inset` for a proposal, no wider than the text needs. Offered less height, it
    /// gives up whole lines as SwiftUI's Text does, so stacks find the bubble just as flexible.
    func size(proposal: ProposedViewSize, inset: NSSize) -> CGSize {
        let width = min((proposal.width ?? .infinity) - 2 * inset.width, .greatestFiniteMagnitude)
        // A zero proposal only asks how narrow the view can get; laying out one glyph per line would cost the most.
        guard width >= 1 else {
            return CGSize(width: max(proposal.width ?? 0, 0), height: ceil(lineHeight) + 2 * inset.height)
        }
        var size = sizes[width] ?? {
            let used = layOut(width: width)
            let size = CGSize(width: min(proposal.width ?? .infinity, ceil(used.width) + 2 * inset.width),
                              height: ceil(max(used.height, lineHeight)) + 2 * inset.height)
            if sizes.count >= 8 { sizes = [:] }
            sizes[width] = size
            return size
        }()
        if let height = proposal.height, height < size.height {
            let lines = max(((height - 2 * inset.height) / lineHeight).rounded(.down), 1)
            size.height = ceil(lines * lineHeight) + 2 * inset.height
        }
        return size
    }

    private var lineHeight: CGFloat {
        let font = textStorage.length > 0 ? textStorage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont : nil
        return layoutManager.defaultLineHeight(for: font ?? .systemFont(ofSize: NSFont.systemFontSize))
    }
}

/// Draws a message with TextKit and leaves its selection to the history's `HistorySelection`, which selects across
/// messages. A text view would keep a selection of its own that competes with it.
final class MessageTextNSView: NSView {
    /// An invisible label over the text area that carries the text, so checks that find message text through
    /// labels, such as the history tests, see it where it is drawn. It neither draws nor takes the mouse.
    private final class Mirror: NSTextField {
        override func draw(_ dirtyRect: NSRect) {}
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }
    }

    private enum Target {
        case file(MessageFileToken)
        case link(URL)
    }

    let text = LaidOutText()
    var textStorage: NSTextStorage { text.textStorage }
    var layoutManager: NSLayoutManager { text.layoutManager }
    var textContainer: NSTextContainer { text.textContainer }
    private(set) var textContainerInset = NSSize.zero
    private(set) var selectedRange = NSRange(location: 0, length: 0)
    private(set) var characterEdges = CharacterEdges("")
    private(set) var messageId = ""
    private(set) weak var selection: HistorySelection?
    private let mirror = Mirror(labelWithString: "")
    private var shown: NSAttributedString?
    private var onAccent = false
    private let preview = TokenPreview<MessageFileToken>()
    private var tokenTracking: NSTrackingArea?
    private var keyObservers: [NSObjectProtocol] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        preview.delay = .milliseconds(300)
        mirror.setAccessibilityElement(false)
        addSubview(mirror)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) {
        nil
    }

    var string: String { textStorage.string }
    var textContainerOrigin: NSPoint { NSPoint(x: textContainerInset.width, y: textContainerInset.height) }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    // The floating panel moves by its background, which must not take a drag that selects text.
    override var mouseDownCanMoveWindow: Bool { false }
    override var needsPanelToBecomeKey: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func show(_ text: NSAttributedString, of messageId: String, inset: NSSize, onAccent: Bool,
              selection: HistorySelection?) {
        var changed = false
        if text !== shown {
            if shown?.isEqual(to: text) != true {
                self.text.set(text)
                characterEdges = CharacterEdges(text.string)
                mirror.stringValue = text.string
                setAccessibilityValue(text.string)
                fitFrame()
                var tokens = false
                text.enumerateAttribute(.messageFile, in: NSRange(location: 0, length: text.length)) { value, _, stop in
                    if value != nil {
                        tokens = true
                        stop.pointee = true
                    }
                }
                preview.hasTokens = tokens
                updateTrackingAreas()
                window?.invalidateCursorRects(for: self)
                needsDisplay = true
                changed = true
            }
            shown = text
        }
        if inset != textContainerInset {
            textContainerInset = inset
            fitFrame()
        }
        if onAccent != self.onAccent {
            self.onAccent = onAccent
            needsDisplay = true
        }
        if messageId != self.messageId || selection !== self.selection {
            if window != nil { self.selection?.unregister(self) }
            self.messageId = messageId
            self.selection = selection
            preview.expand = { [weak selection] token in selection?.expand(token) }
            if window != nil { selection?.register(self) }
        } else if changed {
            selection?.apply(to: self)
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitFrame()
    }

    private func fitFrame() {
        let inset = textContainerInset
        if bounds.width - 2 * inset.width >= 1 { text.layOut(width: bounds.width - 2 * inset.width) }
        guard bounds.width >= 2 * inset.width, bounds.height >= 2 * inset.height else { return }
        mirror.frame = bounds.insetBy(dx: inset.width, dy: inset.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let origin = textContainerOrigin
        if selectedRange.length > 0 {
            let fill: NSColor = switch (onAccent, window?.isKeyWindow == true) {
            case (true, true): .white.withAlphaComponent(0.35)
            case (true, false): .white.withAlphaComponent(0.2)
            case (false, true): .selectedTextBackgroundColor
            case (false, false): .unemphasizedSelectedTextBackgroundColor
            }
            fill.setFill()
            let area = bounds.insetBy(dx: textContainerInset.width, dy: 0)
            let glyphs = layoutManager.glyphRange(forCharacterRange: selectedRange, actualCharacterRange: nil)
            layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs,
                                                  in: textContainer) { rect, _ in
                rect.offsetBy(dx: origin.x, dy: origin.y).intersection(area).fill()
            }
        }
        let visible = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visible, in: textContainer)
        layoutManager.drawBackground(forGlyphRange: glyphs, at: origin)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        keyObservers.forEach(NotificationCenter.default.removeObserver)
        keyObservers = []
        guard let window else {
            preview.close()
            selection?.unregister(self)
            return
        }
        // The selection takes the inactive color while the window is not key.
        keyObservers = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, self.selectedRange.length > 0 { self.needsDisplay = true }
                }
            }
        }
        if !messageId.isEmpty { selection?.register(self) }
    }

    override func viewDidHide() {
        super.viewDidHide()
        selection?.refocusSoon()
    }

    override func becomeFirstResponder() -> Bool {
        selection?.focused(self)
        return true
    }

    func showSelection(_ range: NSRange) {
        guard selectedRange != range else { return }
        selectedRange = range
        needsDisplay = true
    }

    /// The insertion point nearest to `point`: padding and the space beside a line map to the nearest place in the
    /// text, and a line ends before its line break.
    func characterIndexForInsertion(at point: NSPoint) -> Int {
        let length = textStorage.length
        guard length > 0 else { return 0 }
        let origin = textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        if local.y < 0 { return 0 }
        if local.y >= layoutManager.usedRect(for: textContainer).maxY { return length }
        var fraction: CGFloat = 0
        let index = layoutManager.characterIndex(for: local, in: textContainer,
                                                 fractionOfDistanceBetweenInsertionPoints: &fraction)
        guard index < length else { return length }
        // The point falls on a whole character: an emoji, a letter with its marks or a CRLF, never part of one.
        let character = characterEdges.character(at: index)
        let first = (textStorage.string as NSString).character(at: character.location)
        let breaksLine = [0x0A, 0x0D, 0x2028, 0x2029].contains(first)
        return fraction > 0.5 && !breaksLine ? NSMaxRange(character) : character.location
    }

    override func mouseDown(with event: NSEvent) {
        preview.close()
        guard let selection, let window else { return }
        let point = convert(event.locationInWindow, from: nil)
        window.makeFirstResponder(self)
        let index = characterIndexForInsertion(at: point)
        switch event.clickCount {
        case 1:
            let target = target(at: point)
            let start = HistorySelection.Position(messageId: messageId, offset: index)
            guard !selection.track(from: event, start: start, in: window, scrollView: enclosingScrollView) else { return }
            switch target {
            case .file(let token): selection.openFile(token.url)
            case .link(let url): selection.openURL(url)
            case nil: break
            }
        case 2:
            guard textStorage.length > 0 else { return }
            select(textStorage.doubleClick(at: min(index, textStorage.length - 1)))
        default:
            select((textStorage.string as NSString).paragraphRange(for: NSRange(location: index, length: 0)))
        }
    }

    private func select(_ range: NSRange) {
        selection?.select(from: .init(messageId: messageId, offset: range.location),
                          to: .init(messageId: messageId, offset: NSMaxRange(range)))
    }

    @objc func copy(_ sender: Any?) {
        selection?.copy()
    }

    override func selectAll(_ sender: Any?) {
        select(NSRange(location: 0, length: textStorage.length))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "").target = self
        return menu
    }

    private func character(at point: NSPoint) -> Int? {
        guard textStorage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layoutManager.glyphIndex(for: local, in: textContainer)
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        return rect.contains(local) ? layoutManager.characterIndexForGlyph(at: glyph) : nil
    }

    private func target(at point: NSPoint) -> Target? {
        guard let index = character(at: point) else { return nil }
        if let token = textStorage.attribute(.messageFile, at: index, effectiveRange: nil) as? MessageFileToken {
            return .file(token)
        }
        switch textStorage.attribute(.link, at: index, effectiveRange: nil) {
        case let url as URL: return .link(url)
        case let string as String: return URL(string: string).map(Target.link)
        default: return nil
        }
    }

    private func rects(of range: NSRange) -> [NSRect] {
        let origin = textContainerOrigin
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rects: [NSRect] = []
        layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs,
                                              in: textContainer) { rect, _ in
            rects.append(rect.offsetBy(dx: origin.x, dy: origin.y))
        }
        return rects
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .iBeam)
        let all = NSRange(location: 0, length: textStorage.length)
        for key in [NSAttributedString.Key.link, .messageFile] {
            textStorage.enumerateAttribute(key, in: all) { value, range, _ in
                guard value != nil else { return }
                for rect in rects(of: range) { addCursorRect(rect, cursor: .pointingHand) }
            }
        }
    }

    private func tokenHit(at event: NSEvent) -> TokenPreview<MessageFileToken>.Hit? {
        guard let index = character(at: convert(event.locationInWindow, from: nil)) else { return nil }
        var range = NSRange(location: 0, length: 0)
        guard let token = textStorage.attribute(.messageFile, at: index, effectiveRange: &range) as? MessageFileToken,
              let rect = rects(of: range).first else { return nil }
        return .init(token: token, rect: rect)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tokenTracking {
            removeTrackingArea(tokenTracking)
            self.tokenTracking = nil
        }
        guard preview.hasTokens else { return }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                  owner: self)
        addTrackingArea(area)
        tokenTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        preview.hover(tokenHit(at: event), in: self)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if event.trackingArea === tokenTracking { preview.leave() }
    }
}

extension MessageTextNSView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(copy(_:)) ? selection?.hasSelection == true : true
    }
}
