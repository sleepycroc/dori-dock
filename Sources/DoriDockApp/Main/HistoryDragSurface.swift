import AppKit
import SwiftUI

/// Sits behind the rows of a history and starts a selection from the gaps between and beside messages.
struct HistoryDragSurface: NSViewRepresentable {
    @Environment(\.historySelection) private var selection

    func makeNSView(context: Context) -> Surface {
        Surface()
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.selection = selection
    }

    final class Surface: NSView {
        weak var selection: HistorySelection?

        override var mouseDownCanMoveWindow: Bool { false }
        override var needsPanelToBecomeKey: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let selection, let window else { return super.mouseDown(with: event) }
            selection.track(from: event, start: nil, in: window, scrollView: enclosingScrollView)
        }
    }
}
