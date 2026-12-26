import AppKit
import SwiftUI

/// Reaches the AppKit scroll view that draws a SwiftUI scroll view.
///
/// Placed in the scroll view's content, it finds the scroll view around itself, hands it over, and from then on
/// reports each time that scroll view shows another part of its content.
struct ScrollViewFinder: NSViewRepresentable {
    let found: (NSScrollView) -> Void
    let scrolled: () -> Void

    func makeNSView(context: Context) -> NSView {
        Marker(found: found, scrolled: scrolled)
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

private final class Marker: NSView {
    private let found: (NSScrollView) -> Void
    private let scrolled: () -> Void

    init(found: @escaping (NSScrollView) -> Void, scrolled: @escaping () -> Void) {
        self.found = found
        self.scrolled = scrolled
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard window != nil, let scroll = enclosingScrollView else { return }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(clipMoved),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        found(scroll)
    }

    @objc private func clipMoved(_ notification: Notification) {
        scrolled()
    }
}
