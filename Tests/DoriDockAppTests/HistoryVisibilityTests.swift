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

    private struct Snapshot: Equatable {
        let viewport: CGRect
        let document: CGRect
        let rows: [CGRect]

        var bottomGap: CGFloat { document.maxY - viewport.maxY }

        func largestHole(padding: CGFloat) -> CGFloat {
            let visible = viewport.intersection(document.insetBy(dx: 0, dy: padding))
            var edge = visible.minY
            var hole: CGFloat = 0
            for row in rows {
                hole = max(hole, row.minY - edge)
                edge = max(edge, row.maxY)
            }
            return max(hole, visible.maxY - edge)
        }
    }

    private func snapshot(_ scroll: NSScrollView, document: NSView) -> Snapshot {
        let viewport = scroll.documentVisibleRect
        let rows = descendants(of: document).compactMap { view -> CGRect? in
            guard let field = view as? NSTextField, !field.isHiddenOrHasHiddenAncestor,
                  field.stringValue.hasPrefix("Update ") else { return nil }
            // The owner bubble adds 8 points above and below the text, then a timestamp and spacing.
            var row = field.convert(field.bounds, to: document).insetBy(dx: 0, dy: -8)
            row.size.height += 16
            return row.intersects(viewport) ? row : nil
        }.sorted { $0.minY < $1.minY }
        return Snapshot(viewport: viewport, document: document.bounds, rows: rows)
    }

    @Test(.serialized, arguments: [false, true], [false, true])
    func historyFillsViewportOnOpenScrollAppendAndSwitch(compact: Bool, scrollUp: Bool) async throws {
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
        let padding: CGFloat = compact ? 12 : 20
        let spacing: CGFloat = compact ? 10 : 14
        func settle(_ label: String) async throws -> Snapshot {
            host.layoutSubtreeIfNeeded()
            let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
            let document = try #require(scroll.documentView)
            let deadline = ContinuousClock.now + .seconds(1)
            var previous = snapshot(scroll, document: document)
            var stable = 0
            repeat {
                await Task.yield()
                host.layoutSubtreeIfNeeded()
                window.display()
                CATransaction.flush()
                let current = snapshot(scroll, document: document)
                stable = current == previous ? stable + 1 : 0
                previous = current
            } while stable < 5 && ContinuousClock.now < deadline
            #expect(stable >= 5, "Unsettled viewport: \(label)")
            #expect(!previous.rows.isEmpty, "Blank viewport: \(label)")
            let hole = previous.largestHole(padding: padding)
            #expect(hole <= spacing + 2, "Missing history: \(label)")
            return previous
        }
        for count in 98...101 {
            // Sending clears a multiline draft, expanding the viewport in the same update.
            if count == 99 {
                window.setContentSize(CGSize(width: size.width, height: compact ? 441 : 558))
            }
            let items = Array(messages.prefix(count))
            host.rootView = ConversationView(profile: profile, messages: items, compact: compact)
            var state = try await settle("\(count) messages")
            #expect(abs(state.bottomGap) <= padding)
            if scrollUp && count == 98 {
                let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
                for step in 1...10 {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: state.viewport.minY - 120))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    let next = try await settle("scroll \(step)")
                    #expect(next.viewport.minY < state.viewport.minY)
                    #expect(next.bottomGap > state.bottomGap, "Snapped back on scroll \(step)")
                    state = next
                }
            }
        }
        let other = messages.prefix(98).map { message in
            DockMessage(id: "other-\(message.id)", threadId: "other", role: .owner,
                        text: message.text, source: .text, createdAt: message.createdAt)
        }
        host.rootView = ConversationView(profile: profile, messages: other, compact: compact)
        let switched = try await settle("thread switch")
        #expect(abs(switched.bottomGap) <= padding)
    }
}
