import AppKit

/// Keeps a lazy history where it belongs: on its newest message when one arrives, and otherwise on the rows the
/// reader is looking at.
///
/// A lazy stack knows the frame of a row only while it displays that row, so the height of its content is partly an
/// estimate, and so is the place of every row it does not display. Whenever it measures a row, the rows after that
/// one move. Two things follow from that.
///
/// The end of the content is the one place that needs no row to aim at. To show the newest message the landing
/// scrolls there, lets the stack measure what it then displays, and does so again until the newest row is displayed
/// and ends at the bottom of the viewport.
///
/// While the reader scrolls, the stack can move the rows on display, or put others in their place. The landing then
/// scrolls as far as the stack moved them, which leaves them where the reader had them.
///
/// After a far move the stack can also leave out rows that belong in the viewport. The landing then asks for
/// another update, in which the stack lays them out.
///
/// It moves the scroll view itself, as a reader does, so nothing it asked for is still waiting to be carried out
/// when the reader scrolls.
@MainActor
final class HistoryLanding {
    /// What a scroll view shows of its content.
    private struct Place {
        let offset: CGFloat
        let viewport: CGFloat
        /// The offset that shows the end of the content.
        let end: CGFloat

        var atEnd: Bool { offset >= end - 0.5 }
        var pastEnd: Bool { offset > end + 0.5 }

        @MainActor
        init?(_ scroll: NSScrollView) {
            guard let document = scroll.documentView else { return nil }
            let visible = scroll.documentVisibleRect
            offset = visible.minY
            viewport = visible.height
            end = max(document.frame.height - visible.height, 0)
        }
    }

    /// Where the reader has scrolled to, and the rows that were on display there.
    private struct Reading {
        /// Offset at which the rows were noted.
        let noted: CGFloat
        /// Offset the reader's own scrolling has reached since.
        var offset: CGFloat
        /// Top edges of those rows as the stack had them then, from the first one down.
        let tops: [(row: String, top: CGFloat)]
    }

    /// What a decision asks for.
    private enum Step: Equatable {
        /// Nothing: the view is where it belongs, or cannot be brought there.
        case rest
        /// Another pass, in which the stack can catch up.
        case wait
        /// A move to an offset, and another pass.
        case move(CGFloat)
    }

    /// How long the landing works on one thing before it leaves the view where it is.
    private static let patience: Duration = .milliseconds(1500)
    /// The most that one pass counts toward that, so that a pause in the view's updates does not use it up.
    private static let longestPass: Duration = .milliseconds(100)
    /// How many passes the content gets to grow before an offset beyond its end is given up.
    private static let growth = 3

    private weak var scroll: NSScrollView?
    /// Asks for another update of the view, after which the landing takes its next step.
    private var update: () -> Void = {}
    private var rows = HistoryRows()
    /// Whether the newest row is on its way to the bottom.
    private var landing = false
    private var reading: Reading?
    /// Moves since the last decision that the landing did not make itself.
    private var moves: [CGFloat] = []
    /// How far the view has moved since the last decision in ways that are neither the landing's nor the reader's.
    private var cut: CGFloat = 0
    /// Whether the landing itself is moving the view.
    private var moving = false
    /// How many passes in a row have found the view in place, or have waited for the stack.
    private var passes = 0
    private var spent: Duration = .zero
    private var latest: ContinuousClock.Instant?
    /// Offset the scroll view last moved to.
    private var seen: CGFloat = 0
    /// Whether the reader has scrolled down to the end of the content, which no landing has answered yet.
    private var arrived = false
    private var scheduled = false

    /// Starts bringing the last of `rows` to the bottom, in place of anything else under way.
    func land(on rows: [String], in layout: HistoryRows.Layout, update: @escaping () -> Void) {
        self.rows.list(rows)
        self.rows.layout = layout
        self.update = update
        landing = !rows.isEmpty
        reading = nil
        rest()
        schedule()
    }

    func attach(_ scroll: NSScrollView) {
        self.scroll = scroll
        seen = scroll.documentVisibleRect.minY
        schedule()
    }

    /// Records the rows the stack displays after a layout pass.
    func rowsDisplayed(_ rows: [String]) {
        self.rows.display(rows)
        schedule()
    }

    /// Notes a row the stack has laid out, which also stands in for the report of the displayed rows where the
    /// system has none.
    func appeared(_ row: String) {
        rows.layOut(row)
        guard #unavailable(macOS 15) else { return }
        rows.show(row)
        schedule()
    }

    func disappeared(_ row: String) {
        rows.discard(row)
        guard #unavailable(macOS 15) else { return }
        rows.hide(row)
        schedule()
    }

    func measured(_ report: HistoryRows.Report) {
        rows.record(report)
        schedule()
    }

    /// Takes the next step after the update the landing asked for.
    func updated() {
        schedule()
    }

    /// Looks at where the scroll view has just moved to, whoever moved it.
    func scrolled() {
        guard let scroll, let place = Place(scroll) else { return }
        let step = place.offset - seen
        seen = place.offset
        guard !moving else { return }
        // A move past the end is the stack making up for rows that grew, before the content has grown to hold it.
        // A move up that stops at the end is the scroll view cutting that short, or following content that shrank.
        // Neither is the reader's.
        guard !place.pastEnd, step > 0 || !place.atEnd else {
            cut += step
            return
        }
        if landing {
            // The reader's scrolling comes first.
            guard step < -0.5 else { return }
            landing = false
            rest()
        } else {
            reading?.offset += step
            moves.append(step)
            // Only a move down to the end asks for the newest message.
            if step > 0.5, place.atEnd { arrived = true } else if step < -0.5 { arrived = false }
        }
        schedule()
    }

    private func rest() {
        passes = 0
        spent = .zero
        latest = nil
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        // One decision per update of the view, made once everything in that update has reported.
        Task { @MainActor in
            self.scheduled = false
            self.decide()
        }
    }

    private func decide() {
        guard let scroll, let newest = rows.newest, let place = Place(scroll) else { return }
        var settled = rows.displayed.contains(newest) && place.atEnd
        if #available(macOS 15, *), place.end > 0 {
            // The content is cut to the newest row there, so the two end at the same place.
            settled = settled && abs(rows.report(of: newest)?.gap ?? .infinity) <= 1
        }
        if arrived, !landing, !settled {
            // The end of the scroll view is where the newest message belongs, but the stack can report a height
            // that ends on older rows. A reader who scrolls to that end has asked for the newest message.
            landing = true
            reading = nil
            rest()
        }
        arrived = false
        let now = ContinuousClock.now
        spent += min(latest.map { now - $0 } ?? .zero, Self.longestPass)
        latest = now
        var step: Step
        if rows.displayed.isEmpty, place.offset > 0 {
            // No row is displayed, so the view is past every row the stack has placed. They start again further
            // up. A view at rest gets one more pass first, in which its rows may only be late.
            passes = landing ? 0 : passes + 1
            step = landing || passes > 1 ? .move(max(place.offset - place.viewport, 0)) : .wait
            if step != .wait { reading = nil }
        } else if landing, settled {
            // One more pass confirms the place, because the stack can still move its rows in the pass after a scroll.
            passes += 1
            step = passes > 1 ? .rest : .wait
        } else if landing {
            passes = 0
            step = place.atEnd ? .wait : .move(place.end)
        } else {
            step = keep(at: place)
        }
        moves.removeAll()
        cut = 0
        if step == .rest || spent >= Self.patience {
            landing = false
            reading = Reading(noted: place.offset, offset: place.offset, tops: rows.tops)
            // After a far move the stack can leave out rows that belong in the viewport, and it lays them out in
            // its next update. A view that is missing rows is not at rest yet.
            let open = rows.uncovered(in: place.offset..<place.offset + place.viewport)
            guard step == .rest, open > rows.layout.spacing + 0.5, spent < Self.patience else {
                rest()
                return
            }
            passes = 0
            step = .wait
        }
        if case .move(let offset) = step { move(scroll, to: offset) }
        update()
    }

    /// What it takes to put the rows the reader was looking at back in place, if the stack has moved them.
    private func keep(at place: Place) -> Step {
        // A view pulled past the end comes back by itself.
        guard !place.pastEnd else { return .rest }
        // A row that is still on display tells exactly how far the stack has moved the others. Without one, the
        // heights the rows in between last reported tell about how far.
        guard var reading,
              let known = reading.tops.first(where: { rows.displayed.contains($0.row) }) ?? reading.tops.first,
              let top = rows.top(of: known.row) else { return .rest }
        let shift = top - known.top
        // The stack makes up for rows it moves by scrolling as far as it moved them, and the scroll view can cut
        // part of that. Moves that complete that distance were the stack's, not the reader's.
        if abs(shift) > 0.5, let made = run(of: moves, adding: shift - cut) {
            reading.offset -= made
            self.reading = reading
        }
        // Rows the reader has scrolled a whole viewport away from are not expected on display.
        guard abs(reading.offset - reading.noted) < place.viewport else { return .rest }
        let offset = reading.offset + shift
        // Nothing is above the start of the content, so a view at the start cannot go where rows there moved up.
        if abs(offset - place.offset) <= 0.5 || (offset < 0 && place.offset <= 0.5) { return .rest }
        guard offset <= place.end + 0.5 else {
            // The content has yet to grow far enough to hold that offset.
            passes += 1
            return passes < Self.growth ? .wait : .rest
        }
        return .move(max(offset, 0))
    }

    /// The sum of the moves, one after another as the stack makes them within a pass, that comes within a point of
    /// `distance`.
    private func run(of moves: [CGFloat], adding distance: CGFloat) -> CGFloat? {
        var best: CGFloat?
        for start in moves.indices {
            var sum: CGFloat = 0
            for move in moves[start...] {
                sum += move
                if abs(sum - distance) <= min(1, abs((best ?? .infinity) - distance)) { best = sum }
            }
        }
        return best
    }

    private func move(_ scroll: NSScrollView, to offset: CGFloat) {
        // The visible part starts below the clip view's own origin where the scroll view has insets.
        let inset = scroll.documentVisibleRect.minY - scroll.contentView.bounds.minY
        moving = true
        scroll.contentView.scroll(to: NSPoint(x: scroll.contentView.bounds.minX, y: offset - inset))
        scroll.reflectScrolledClipView(scroll.contentView)
        moving = false
    }
}
