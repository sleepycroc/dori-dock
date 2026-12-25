import AppKit
@testable import DoriDockApp
import DoriDockCore
import SwiftUI
import Testing

@MainActor
struct HistoryVisibilityTests {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @Test(.serialized, arguments: [false, true])
    func lastMessagesStayVisibleOnOpenAndAppend(compact: Bool) async throws {
        _ = NSApplication.shared
        let size = compact ? CGSize(width: 380, height: 393) : CGSize(width: 720, height: 446)
        let frame = CGRect(origin: CGPoint(x: -30000, y: -30000), size: size)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let profile = DoriProfile(id: "test", name: "Test", workingDirectory: ".")
        let host = NSHostingView(rootView: ConversationView(profile: profile, messages: [], compact: compact))
        host.sizingOptions = []
        window.contentView = host
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        host.layoutSubtreeIfNeeded()
        let messages = (0..<101).map { index in
            let lines = index % 7 == 1 ? 65 : (index % 7 == 4 ? 15 : 1)
            let text = String(repeating: "**Update** \(index) with details on the pending work.\n", count: lines)
            return DockMessage(id: "\(index)", threadId: "thread", role: .owner,
                               text: text, source: .text, createdAt: .now)
        }
        for count in 98...101 {
            // Sending clears a multiline draft, expanding the viewport in the same update.
            if count == 99 {
                window.setContentSize(CGSize(width: size.width, height: compact ? 441 : 558))
            }
            let items = Array(messages.prefix(count))
            host.rootView = ConversationView(profile: profile, messages: items, compact: compact)
            host.layoutSubtreeIfNeeded()
            let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
            let document = try #require(scroll.documentView)
            let deadline = ContinuousClock.now + .seconds(1)
            let padding: CGFloat = compact ? 12 : 20
            var visible = false
            var gap: CGFloat = 0
            var previous = CGRect.null
            var stable = 0
            repeat {
                await Task.yield()
                host.layoutSubtreeIfNeeded()
                window.display()
                let rect = scroll.documentVisibleRect
                // A correct scroll offset alone can leave every selectable message offscreen.
                visible = descendants(of: document).contains { view in
                    String(describing: type(of: view)) == "SelectionTextField"
                        && !view.isHiddenOrHasHiddenAncestor
                        && rect.intersects(view.convert(view.bounds, to: document))
                }
                gap = abs(document.bounds.maxY - rect.maxY)
                stable = rect == previous ? stable + 1 : 0
                previous = rect
            } while (!visible || gap > padding || stable < 3) && ContinuousClock.now < deadline
            #expect(visible, "No message intersects the viewport at \(count) messages")
            #expect(gap <= padding, "History is not at the bottom at \(count) messages")
            #expect(stable >= 3, "Viewport did not settle at \(count) messages")
        }
    }
}
