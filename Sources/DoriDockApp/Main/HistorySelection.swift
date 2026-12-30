import AppKit
import DoriDockCore
import SwiftUI

private struct HistorySelectionKey: EnvironmentKey {
    static let defaultValue: HistorySelection? = nil
}

extension EnvironmentValues {
    var historySelection: HistorySelection? {
        get { self[HistorySelectionKey.self] }
        set { self[HistorySelectionKey.self] = newValue }
    }
}

/// The text selected in one thread's history, which can run across messages, and the actions of its message text.
///
/// The selection is kept as message ids and UTF-16 offsets, so it outlives the text views that show it: a view that
/// joins the history, whether recycled by a lazy stack or rebuilt when the history changes layout, takes its part.
@MainActor
final class HistorySelection {
    struct Position: Equatable {
        var messageId: String
        var offset: Int
    }

    private struct Row {
        let id: String
        let place: Int
        let view: MessageTextNSView
        let frame: NSRect
    }

    private struct Live {
        weak var view: MessageTextNSView?
    }

    /// Receives copied text; nil copies to the general pasteboard.
    private(set) var pasteboard: NSPasteboard?
    private(set) var openURL: (URL) -> Void = { _ in }
    private(set) var openFile: (URL) -> Void = { _ in }
    private(set) var expand: (MessageFileToken) -> Void = { _ in }
    private(set) var anchor: Position?
    private(set) var focus: Position?
    private var messages: [DockMessage] = []
    private var places: [String: Int] = [:]
    private var views: [String: Live] = [:]
    /// The window whose first responder is, or was until AppKit took it away, one of the message views.
    private weak var focusWindow: NSWindow?

    func sync(messages: [DockMessage], pasteboard: NSPasteboard?, openURL: @escaping (URL) -> Void,
              openFile: @escaping (URL) -> Void, expand: @escaping (MessageFileToken) -> Void) {
        self.pasteboard = pasteboard
        self.openURL = openURL
        self.openFile = openFile
        self.expand = expand
        guard messages != self.messages else { return }
        if messages.first?.threadId != self.messages.first?.threadId {
            anchor = nil
            focus = nil
        }
        self.messages = messages.filter { $0.role != .system }
        places = Dictionary(self.messages.enumerated().map { ($1.id, $0) }) { first, _ in first }
        if let anchor, let focus, places[anchor.messageId] == nil || places[focus.messageId] == nil {
            self.anchor = nil
            self.focus = nil
        }
        apply()
    }

    func register(_ view: MessageTextNSView) {
        views[view.messageId] = Live(view: view)
        apply(to: view)
        refocus()
    }

    func unregister(_ view: MessageTextNSView) {
        if views[view.messageId]?.view === view {
            views[view.messageId] = nil
        }
        refocusSoon()
    }

    func focused(_ view: MessageTextNSView) {
        focusWindow = view.window
    }

    /// Gives focus back to a message view after AppKit took it from one that a lazy stack hid or removed, so
    /// the selection stays copyable. Views that leave together still have their window until all are gone, so
    /// the heir is chosen after.
    func refocusSoon() {
        guard focusWindow != nil else { return }
        Task { @MainActor [weak self] in self?.refocus() }
    }

    private func refocus() {
        guard let window = focusWindow, hasSelection else { return }
        if let responder = window.firstResponder as? NSView, responder.window === window,
           !responder.isHiddenOrHasHiddenAncestor {
            // Focus moved on to another view, such as the composer.
            if !(responder is MessageTextNSView) { focusWindow = nil }
            return
        }
        let selected = [focus, anchor].compactMap { $0.flatMap { views[$0.messageId]?.view } }
        guard let heir = (selected + rows().map(\.view)).first(where: { $0.window === window && !$0.isHiddenOrHasHiddenAncestor })
        else { return }
        window.makeFirstResponder(heir)
    }

    func apply(to view: MessageTextNSView) {
        view.showSelection(range(in: view))
    }

    private func apply() {
        for live in views.values {
            if let view = live.view { apply(to: view) }
        }
    }

    private func range(in view: MessageTextNSView) -> NSRange {
        let length = view.string.utf16.count
        guard let (start, end) = ordered(), let place = places[view.messageId],
              let first = places[start.messageId], let last = places[end.messageId],
              first...last ~= place else { return NSRange(location: 0, length: 0) }
        return view.characterEdges.range(from: place == first ? start.offset : 0, to: place == last ? end.offset : length)
    }

    private func ordered() -> (Position, Position)? {
        guard let anchor, let focus, let from = places[anchor.messageId], let to = places[focus.messageId] else {
            return nil
        }
        return (from, anchor.offset) <= (to, focus.offset) ? (anchor, focus) : (focus, anchor)
    }

    func select(from anchor: Position, to focus: Position) {
        self.anchor = anchor
        self.focus = focus
        apply()
    }

    func clear() {
        anchor = nil
        focus = nil
        apply()
    }

    var hasSelection: Bool {
        guard let (start, end) = ordered() else { return false }
        return start != end
    }

    /// The selected text, sliced from the messages rather than from the views, since rows between the ends of a
    /// long selection may have no view.
    var selectedText: String {
        guard let (start, end) = ordered(), let first = places[start.messageId], let last = places[end.messageId]
        else { return "" }
        return (first...last).map { place in
            let text = MessageText.attributed(for: messages[place]).string as NSString
            let range = MessageText.characterEdges(for: messages[place])
                .range(from: place == first ? start.offset : 0, to: place == last ? end.offset : text.length)
            return text.substring(with: range)
        }.joined(separator: "\n")
    }

    func copy() {
        guard hasSelection else { return }
        let board = pasteboard ?? .general
        board.clearContents()
        board.setString(selectedText, forType: .string)
    }

    /// Follows a drag that began with `down` until the mouse button goes up, and reports whether the mouse moved
    /// far enough to count as a drag. A drag that begins outside any message, `start` being nil, starts at the
    /// nearest message in the direction it takes. A click without a drag clears the selection.
    @discardableResult
    func track(from down: NSEvent, start: Position?, in window: NSWindow, scrollView: NSScrollView?) -> Bool {
        let origin = location(of: down, in: window)
        var anchor = start
        var dragged = false
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let point = location(of: event, in: window)
            if !dragged, hypot(point.x - origin.x, point.y - origin.y) >= 3 {
                dragged = true
                // Window coordinates grow upward, so a drag down the history lowers y.
                anchor = anchor ?? position(at: origin, downward: point.y < origin.y)
            }
            if dragged, let anchor, let focus = position(at: point, after: anchor) {
                select(from: anchor, to: focus)
            }
            if event.type == .leftMouseUp { break }
            scrollView?.contentView.autoscroll(with: event)
        }
        if !dragged {
            clear()
        } else if !(window.firstResponder is MessageTextNSView), let focus,
                  let view = views[focus.messageId]?.view ?? anchor.flatMap({ views[$0.messageId]?.view }) {
            window.makeFirstResponder(view)
        }
        return dragged
    }

    /// Where `event` happened, in `window`'s coordinates. An event without a window has its location on the
    /// screen; one from another window is converted through the screen.
    private func location(of event: NSEvent, in window: NSWindow) -> NSPoint {
        switch event.window {
        case let source? where source === window: event.locationInWindow
        case let source?: window.convertPoint(fromScreen: source.convertPoint(toScreen: event.locationInWindow))
        case nil: window.convertPoint(fromScreen: event.locationInWindow)
        }
    }

    private func rows() -> [Row] {
        views.values.compactMap { live -> Row? in
            guard let view = live.view, view.window != nil, !view.isHiddenOrHasHiddenAncestor,
                  let place = places[view.messageId] else { return nil }
            return Row(id: view.messageId, place: place, view: view, frame: view.convert(view.bounds, to: nil))
        }.sorted { $0.place < $1.place }
    }

    private func position(at point: NSPoint, in rows: [Row]) -> Position? {
        if let row = rows.first(where: { $0.frame.contains(point) })
            ?? rows.first(where: { (($0.frame.minY)...($0.frame.maxY)).contains(point.y) }) {
            let x = min(max(point.x, row.frame.minX), row.frame.maxX)
            let local = row.view.convert(NSPoint(x: x, y: point.y), from: nil)
            return Position(messageId: row.id, offset: row.view.characterIndexForInsertion(at: local))
        }
        return nil
    }

    /// Where a drag that begins at `point` starts: in the gap between two messages that is the start of the one
    /// below when it heads down, and the end of the one above when it heads up.
    private func position(at point: NSPoint, downward: Bool) -> Position? {
        let rows = rows()
        if let position = position(at: point, in: rows) { return position }
        let above = rows.last { $0.frame.minY > point.y }
        let below = rows.first { $0.frame.maxY < point.y }
        return downward ? (below.map(start) ?? above.map(end)) : (above.map(end) ?? below.map(start))
    }

    /// Where a drag from `anchor` reaches at `point`: in a gap that is the end of the message above while the
    /// drag runs down the history, and the start of the message below while it runs up.
    private func position(at point: NSPoint, after anchor: Position) -> Position? {
        let rows = rows()
        if let position = position(at: point, in: rows) { return position }
        let above = rows.last { $0.frame.minY > point.y }
        let below = rows.first { $0.frame.maxY < point.y }
        if let above, below == nil || above.place >= places[anchor.messageId] ?? 0 { return end(above) }
        return below.map(start)
    }

    private func start(_ row: Row) -> Position {
        Position(messageId: row.id, offset: 0)
    }

    private func end(_ row: Row) -> Position {
        Position(messageId: row.id, offset: row.view.string.utf16.count)
    }
}

/// The edges of a text's characters as UTF-16 offsets. A character is an extended grapheme cluster (UAX #29): an
/// emoji with its modifiers, a letter with its marks, or a CRLF line break, while a mark after a line break stands
/// alone.
struct CharacterEdges {
    private let offsets: [Int]

    init(_ text: String) {
        var offsets = [0]
        var offset = 0
        for character in text {
            offset += character.utf16.count
            offsets.append(offset)
        }
        self.offsets = offsets
    }

    var length: Int { offsets[offsets.count - 1] }

    /// The character at `index`, an offset inside the text.
    func character(at index: Int) -> NSRange {
        let place = last(atMost: index)
        return NSRange(location: offsets[place], length: offsets[place + 1] - offsets[place])
    }

    /// The range from `lower` to `upper`, clamped to the text and widened to whole characters.
    func range(from lower: Int, to upper: Int) -> NSRange {
        let lower = max(min(lower, length), 0)
        let upper = max(min(upper, length), lower)
        let start = offsets[last(atMost: lower)]
        let place = last(atMost: upper)
        let end = offsets[place] == upper ? upper : offsets[place + 1]
        return NSRange(location: start, length: end - start)
    }

    /// Where in `offsets` the largest offset not above `value` is.
    private func last(atMost value: Int) -> Int {
        var low = 0
        var high = offsets.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if offsets[middle] <= value { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
