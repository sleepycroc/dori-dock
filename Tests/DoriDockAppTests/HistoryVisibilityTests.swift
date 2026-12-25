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

    enum Scenario: Hashable, CaseIterable {
        case append, scroll, resize, height, deepWidth, tallFirst, seam, returnToEnd
        /// Opens a thread of this many messages, then switches to another one of the same length.
        case shortSwitch(Int)
        /// Opens a short thread and adds to it until it is no longer laid out whole.
        case shortAppend
        /// Switches from a short thread to a long one and back.
        case crossSwitch

        static let allCases: [Scenario] = [
            .append, .scroll, .resize, .height, .deepWidth, .tallFirst, .seam, .returnToEnd, .shortAppend, .crossSwitch,
        ] + [12, 13, 14, 15, 20].map(Scenario.shortSwitch)

        var moves: Int {
            switch self {
            case .append, .shortSwitch, .shortAppend, .crossSwitch: 0
            case .returnToEnd: 15
            case .scroll: 40
            case .resize, .height: 3
            case .deepWidth: 28
            case .tallFirst: 12
            case .seam: 80
            }
        }

        var counts: ClosedRange<Int> {
            switch self {
            case .tallFirst: 110...112
            case .seam: 300...301
            case .shortSwitch(let count): count...count
            case .shortAppend: 13...15
            case .crossSwitch: 12...12
            case .returnToEnd: 98...98
            case .append, .scroll, .resize, .height, .deepWidth: 98...101
            }
        }

        func resized(_ size: CGSize) -> CGSize? {
            switch self {
            case .resize: CGSize(width: size.width + 100, height: size.height)
            case .height: CGSize(width: size.width, height: size.height - 16)
            case .deepWidth: CGSize(width: size.width + 5, height: size.height)
            case .append, .scroll, .tallFirst, .seam, .returnToEnd, .shortSwitch, .shortAppend, .crossSwitch: nil
            }
        }

        /// How many messages the thread that the test switches to at the end has.
        var otherCount: Int { self == .crossSwitch ? 98 : counts.lowerBound }
    }

    @Test(.serialized, arguments: [false, true], Scenario.allCases)
    func historyFillsViewportOnOpenScrollAppendAndSwitch(compact: Bool, scenario: Scenario) async throws {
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
        let counts = scenario.counts
        let messages = (0..<max(counts.upperBound, scenario.otherCount)).map { index in
            let lines = scenario == .tallFirst ? (index == 0 ? 32 : 1) : (index % 7 == 1 ? 65 : (index % 7 == 4 ? 15 : 1))
            var text = String(repeating: "**Update** \(index) with details on the pending work.\n", count: lines)
            if scenario == .tallFirst { text.removeLast() }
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
                turnRunLoop()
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
        for count in counts {
            // Sending clears a multiline draft, expanding the viewport in the same update.
            if count == counts.lowerBound + 1 {
                window.setContentSize(CGSize(width: size.width, height: compact ? 441 : 558))
            }
            let items = Array(messages.prefix(count))
            host.rootView = ConversationView(profile: profile, messages: items, compact: compact)
            var state = try await settle("\(count) messages")
            state.expectBottom(messages[count - 1].id, padding: padding)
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
                if let changed = scenario.resized(size) {
                    for target in [changed, size] {
                        window.setContentSize(target)
                        let resized = try await settle("resize \(target)")
                        try resized.expectSamePosition(as: state)
                    }
                }
                if scenario == .returnToEnd {
                    // A scroller sets the offset directly, here to the end of the document as the scroll view reports it.
                    scroll.contentView.scroll(to: CGPoint(x: 0, y: state.document.maxY - state.viewport.height))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try await settle("return to end").expectBottom(messages[count - 1].id, padding: padding)
                }
                if scenario == .height || scenario == .deepWidth { return }
            }
        }
        let other = messages.prefix(scenario.otherCount).map { message in
            DockMessage(id: "other-\(message.id)", threadId: "other", role: .owner,
                        text: message.text.replacingOccurrences(of: "**Update** ", with: "**Update** other-"),
                        source: .text, createdAt: message.createdAt)
        }
        host.rootView = ConversationView(profile: profile, messages: other, compact: compact)
        let switched = try await settle("thread switch")
        switched.expectBottom(try #require(other.last).id, padding: padding)
        if scenario == .crossSwitch {
            let first = Array(messages.prefix(counts.lowerBound))
            host.rootView = ConversationView(profile: profile, messages: first, compact: compact)
            try await settle("switch back").expectBottom(try #require(first.last).id, padding: padding)
        }
    }
}
