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

    /// Lets the main run loop handle what is already due, as it does between the layout passes of a running app.
    private func turnRunLoop() {
        RunLoop.main.run(mode: .default, before: Date())
    }

    private struct Row: Equatable {
        let id: String
        let frame: CGRect
    }

    private struct Snapshot: Equatable {
        let viewport: CGRect
        let document: CGRect
        let rows: [Row]

        var bottomGap: CGFloat { document.maxY - viewport.maxY }

        func largestHole(padding: CGFloat) -> CGFloat {
            let visible = viewport.intersection(document.insetBy(dx: 0, dy: padding))
            var edge = visible.minY
            var hole: CGFloat = 0
            for row in rows {
                hole = max(hole, row.frame.minY - edge)
                edge = max(edge, row.frame.maxY)
            }
            return max(hole, visible.maxY - edge)
        }

        func expectBottom(_ id: String, padding: CGFloat) {
            #expect(abs(bottomGap) <= padding)
            #expect(rows.last?.id == id, "Newest message should be visible")
            if let last = rows.last {
                #expect(abs(viewport.maxY - last.frame.maxY) <= padding + 2)
            }
        }

        func expectSamePosition(as original: Snapshot) throws {
            let before = try #require(original.rows.first)
            let after = try #require(rows.first)
            #expect(after.id == before.id)
            let delta = (after.frame.minY - viewport.minY) - (before.frame.minY - original.viewport.minY)
            #expect(abs(delta) <= 2, "Reading position shifted despite unchanged line wrapping")
        }

        /// How far each row that is also in `original` moved within the viewport.
        func shifts(from original: Snapshot) -> [CGFloat] {
            rows.compactMap { row in
                guard let before = original.rows.first(where: { $0.id == row.id }) else { return nil }
                return (row.frame.minY - viewport.minY) - (before.frame.minY - original.viewport.minY)
            }
        }
    }

    private func snapshot(_ scroll: NSScrollView, document: NSView) -> Snapshot {
        let viewport = scroll.documentVisibleRect
        let rows = descendants(of: document).compactMap { view -> Row? in
            guard let field = view as? NSTextField, !field.isHiddenOrHasHiddenAncestor,
                  field.stringValue.hasPrefix("Update "),
                  let id = field.stringValue.dropFirst("Update ".count).split(separator: " ", maxSplits: 1).first
            else { return nil }
            // The owner bubble adds 8 points above and below the text, then a timestamp and spacing.
            var row = field.convert(field.bounds, to: document).insetBy(dx: 0, dy: -8)
            row.size.height += 16
            return row.intersects(viewport) ? Row(id: String(id), frame: row) : nil
        }.sorted { $0.frame.minY < $1.frame.minY }
        return Snapshot(viewport: viewport, document: document.bounds, rows: rows)
    }

    @Test(.serialized, arguments: [false, true], Scenario.allCases)
    func historyFillsViewportOnOpenScrollAppendAndSwitch(compact: Bool, scenario: Scenario) async throws {
        _ = NSApplication.shared
        let size = compact ? CGSize(width: 380, height: 393) : CGSize(width: 720, height: 446)
        let frame = CGRect(origin: CGPoint(x: -30000, y: -30000), size: size)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let profile = DoriProfile(id: "test", name: "Test", workingDirectory: ".")
        let host = NSHostingView(rootView: ConversationView(profile: profile, messages: [], compact: compact,
                                                             openURL: { _ in }))
        host.sizingOptions = []
        window.contentView = host
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        host.layoutSubtreeIfNeeded()
        let counts = scenario.counts
        let messages = (0..<max(counts.upperBound, scenario.otherCount)).map { index in
            var text = String(repeating: "**Update** \(index) with details on the pending work.\n",
                              count: scenario.lines(at: index))
            if scenario == .tallFirst { text.removeLast() }
            return DockMessage(id: "\(index)", threadId: "thread", role: .owner,
                               text: text, source: .text, createdAt: .now)
        }
        let padding: CGFloat = compact ? 12 : 20
        let spacing: CGFloat = compact ? 10 : 14
        /// One update of the view, as a running app makes for each frame.
        func pass() async {
            await Task.yield()
            turnRunLoop()
            host.layoutSubtreeIfNeeded()
            window.display()
            CATransaction.flush()
        }
        func settle(_ label: String) async throws -> Snapshot {
            host.layoutSubtreeIfNeeded()
            let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
            let document = try #require(scroll.documentView)
            var previous = snapshot(scroll, document: document)
            var stable = 0
            // The wait is bounded in passes, not in time: a busy machine makes every pass slower, and that must not
            // fail a history that does come to rest. A landing takes fewer than ten passes, plus the five that
            // confirm it.
            var passes = 0
            repeat {
                await pass()
                passes += 1
                let current = snapshot(scroll, document: document)
                stable = current == previous ? stable + 1 : 0
                previous = current
            } while stable < 5 && passes < 120
            #expect(stable >= 5, "Unsettled viewport: \(label)")
            #expect(!previous.rows.isEmpty, "Blank viewport: \(label)")
            let hole = previous.largestHole(padding: padding)
            #expect(hole <= spacing + 2, "Missing history: \(label)")
            return previous
        }
        for count in counts {
            // Sending clears a multiline draft, expanding the viewport in the same update.
            if count == counts.lowerBound + 1 {
                window.setContentSize(CGSize(width: size.width, height: compact ? 441 : 558))
            }
            let items = Array(messages.prefix(count))
            host.rootView = ConversationView(profile: profile, messages: items, compact: compact, openURL: { _ in })
            var state = try await settle("\(count) messages")
            state.expectBottom(messages[count - 1].id, padding: padding)
            for stop in scenario.stops {
                // A scroller sets the offset directly, here to a part of the range that the scroll view reports.
                let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
                let range = state.document.maxY - state.viewport.height
                scroll.contentView.scroll(to: CGPoint(x: 0, y: (stop * range).rounded()))
                scroll.reflectScrolledClipView(scroll.contentView)
                state = try await settle("drag to \(stop)")
            }
            if scenario.moves > 0 && count == (scenario == .tallFirst ? counts.upperBound : counts.lowerBound) {
                let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
                var seen = Set(state.rows.compactMap { Int($0.id) })
                for step in 1...scenario.moves {
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: state.viewport.minY - 120))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    let next = try await settle("scroll \(step)")
                    #expect(next.viewport.minY < state.viewport.minY)
                    #expect(next.bottomGap > state.bottomGap, "Snapped back on scroll \(step)")
                    // Each move overlaps the previous viewport, so the rows they share move by the step alone.
                    let shifts = next.shifts(from: state)
                    #expect(!shifts.isEmpty && shifts.allSatisfy { abs($0 - 120) <= 240 }, "Jumped on scroll \(step)")
                    seen.formUnion(next.rows.compactMap { Int($0.id) })
                    state = next
                }
                let skipped = Set((seen.min() ?? 0)...(seen.max() ?? 0)).subtracting(seen)
                #expect(skipped.isEmpty, "Skipped messages \(skipped.sorted())")
                for changed in scenario.resizes(of: size) {
                    for target in [changed, size] {
                        window.setContentSize(target)
                        let resized = try await settle("resize \(target)")
                        try resized.expectSamePosition(as: state)
                    }
                }
                if scenario == .returnToEnd || scenario.reversal != nil {
                    // A scroller sets the offset directly, here to the end of the document as the scroll view reports
                    // it.
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: state.document.maxY - state.viewport.height))
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                if scenario == .returnToEnd {
                    try await settle("return to end").expectBottom(messages[count - 1].id, padding: padding)
                }
                if let passes = scenario.reversal {
                    // The reader turns back while the view is still on its way to the newest message.
                    for _ in 0..<passes { await pass() }
                    let document = try #require(scroll.documentView)
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: scroll.documentVisibleRect.minY - 120))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    let moved = snapshot(scroll, document: document)
                    let shifts = try await settle("reverse at end").shifts(from: moved)
                    #expect(!shifts.isEmpty && shifts.allSatisfy { abs($0) <= 2 },
                            "Snapped back after reversing at the end")
                    return
                }
                if scenario == .height || scenario == .deepWidth { return }
            }
        }
        let other = messages.prefix(scenario.otherCount).map { message in
            DockMessage(id: "other-\(message.id)", threadId: "other", role: .owner,
                        text: message.text.replacingOccurrences(of: "**Update** ", with: "**Update** other-"),
                        source: .text, createdAt: message.createdAt)
        }
        let shown = scenario.replies ? Array(other.dropLast()) : other
        host.rootView = ConversationView(profile: profile, messages: shown, compact: compact, openURL: { _ in })
        let switched = try await settle("thread switch")
        switched.expectBottom(try #require(shown.last).id, padding: padding)
        if scenario.replies {
            host.rootView = ConversationView(profile: profile, messages: other, compact: compact, openURL: { _ in })
            var state = try await settle("reply")
            state.expectBottom(try #require(other.last).id, padding: padding)
            let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
            // A reader can scroll up only as far as the history goes.
            for step in 1...scenario.climbs where state.viewport.minY >= 120 {
                scroll.contentView.scroll(to: CGPoint(x: 0, y: state.viewport.minY - 120))
                scroll.reflectScrolledClipView(scroll.contentView)
                let next = try await settle("climb \(step)")
                // Whatever the history does with the rows above the viewport, the ones the reader is looking at
                // move by what the reader scrolled. The height it estimates for the rest is free to change.
                let shifts = next.shifts(from: state)
                #expect(!shifts.isEmpty && shifts.allSatisfy { abs($0 - 120) <= 2 }, "Jumped on climb \(step)")
                state = next
            }
        }
        if scenario == .rewrapped {
            // The other thread's lines are longer: they wrap at the panel's width and not once it is wider.
            let scroll = try #require(descendants(of: host).compactMap { $0 as? NSScrollView }.first)
            for step in 1...3 {
                scroll.contentView.scroll(to: CGPoint(x: 0, y: scroll.documentVisibleRect.minY - 120))
                scroll.reflectScrolledClipView(scroll.contentView)
                _ = try await settle("up \(step) before the rewrap")
            }
            for target in [CGSize(width: size.width + 100, height: size.height), size] {
                window.setContentSize(target)
                _ = try await settle("rewrap \(target)")
            }
        }
        if scenario == .crossSwitch {
            let first = Array(messages.prefix(counts.lowerBound))
            host.rootView = ConversationView(profile: profile, messages: first, compact: compact, openURL: { _ in })
            try await settle("switch back").expectBottom(try #require(first.last).id, padding: padding)
        }
    }
}
