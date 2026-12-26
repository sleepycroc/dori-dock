import AppKit

/// Brings a lazy history to rest where it belongs: on its newest message when one arrives, and otherwise where the
/// reader left it.
///
/// A lazy stack knows the frame of a row only while it displays that row, so the height of its content is partly an
/// estimate, and so is the place of every row it does not display. The end of the content is the one place that
/// needs no row to aim at. To show the newest message the landing scrolls there, lets the stack measure what it then
/// displays, and does so again until the newest row is displayed and ends at the bottom of the viewport. It moves
/// the scroll view itself, as a reader does, so nothing it asked for is still waiting to be carried out when the
/// reader scrolls.
@MainActor
final class HistoryLanding {
    /// What the newest row reports about itself while the stack lays it out.
    struct Newest: Equatable {
        let id: String
        /// Bottom edge within the history.
        let end: CGFloat
        /// Distance from that edge up to the bottom of the viewport.
        let gap: CGFloat?
    }

    /// Where the view is being taken.
    private enum Aim: Equatable {
        /// To the newest row, at the bottom of the viewport.
        case newest
        /// To an offset the stack chose, which the content was still too short for.
        case offset(CGFloat)
        /// To any row at all, from a place where the stack displays none.
        case anyRow
    }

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

    /// How long the landing works toward one aim before it leaves the view where it is.
    private static let patience: Duration = .milliseconds(1500)
    /// The most that one pass counts toward that, so that a pause in the view's updates does not use it up.
    private static let longestPass: Duration = .milliseconds(100)
    /// How many passes the content gets to grow before an offset beyond its end is given up.
    private static let growth = 3

    private weak var scroll: NSScrollView?
    /// Asks for another update of the view, after which the landing takes its next step.
    private var update: () -> Void = {}
    private var newest: String?
    private var aim: Aim?
    private var displayed = Set<String>()
    private var measured: Newest?
    /// Whether the landing itself is moving the view.
    private var moving = false
    /// How many passes in a row have found the view as the aim wants it, or have waited for the content to grow.
    private var passes = 0
    private var spent: Duration = .zero
    private var latest: ContinuousClock.Instant?
    /// Offset the scroll view last moved to.
    private var seen: CGFloat = 0
    /// Whether the reader has scrolled down to the end of the content, which no landing has answered yet.
    private var arrived = false
    private var scheduled = false

    /// Starts bringing `newest` to the bottom, in place of anything else under way.
    func land(on newest: String?, update: @escaping () -> Void) {
        self.newest = newest
        self.update = update
        begin(newest == nil ? nil : .newest)
        schedule()
    }

    func attach(_ scroll: NSScrollView) {
        self.scroll = scroll
        seen = scroll.documentVisibleRect.minY
        schedule()
    }

    /// Records the rows the stack displays after a layout pass.
    func rowsDisplayed(_ rows: [String]) {
        displayed = Set(rows)
        if rows.isEmpty, aim == nil { schedule() }
    }

    /// Stands in for the report of the displayed rows where the system has none.
    func appeared(_ row: String) {
        guard #unavailable(macOS 15) else { return }
        displayed.insert(row)
    }

    func disappeared(_ row: String) {
        guard #unavailable(macOS 15) else { return }
        displayed.remove(row)
    }

    func measured(_ row: Newest) {
        measured = row
    }

    /// Takes the next step after the update the landing asked for.
    func updated() {
        if aim != nil { schedule() }
    }

    /// Looks at where the scroll view has just moved to, whoever moved it.
    func scrolled() {
        guard let scroll, let place = Place(scroll) else { return }
        let step = place.offset - seen
        seen = place.offset
        guard !moving else { return }
        if place.pastEnd {
            // Only the stack moves the view past the end. It does so to keep its rows in place when one above them
            // turns out taller, before the content has grown by as much, and the scroll view then cuts that short.
            if aim != .newest {
                begin(.offset(place.offset))
                schedule()
            }
        } else if case .offset(let offset) = aim {
            // A move up that stops at the end is that cut. Any other move is the reader's, on from there.
            if step > 0 || !place.atEnd { aim = .offset(offset + step) }
        } else if step < -0.5, !place.atEnd {
            // Content that shrinks leaves the view at its new end. Nothing but the reader moves it up to anywhere
            // else, and the reader's scrolling comes first.
            aim = nil
            arrived = false
        } else if aim == nil, step > 0.5, place.atEnd {
            // Only a move down to the end asks for the newest message.
            arrived = true
            schedule()
        }
    }

    private func begin(_ aim: Aim?) {
        self.aim = aim
        arrived = false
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
        guard let scroll, let newest, let place = Place(scroll) else { return }
        var settled = displayed.contains(newest) && place.atEnd
        if #available(macOS 15, *), place.end > 0 {
            // The content is cut to the newest row there, so the two end at the same place.
            settled = settled && measured?.id == newest && abs(measured?.gap ?? .infinity) <= 1
        }
        let blank = displayed.isEmpty && place.offset > 0
        guard let aim else {
            if arrived, !settled {
                // The end of the scroll view is where the newest message belongs, but the stack can report a height
                // that ends on older rows. A reader who scrolls to that end has asked for the newest message.
                begin(.newest)
                schedule()
            } else if blank {
                // A view at rest shows rows. The next pass tells whether these are only late.
                begin(.anyRow)
                update()
            }
            arrived = false
            return
        }
        let now = ContinuousClock.now
        spent += min(latest.map { now - $0 } ?? .zero, Self.longestPass)
        latest = now
        var done = spent >= Self.patience
        switch aim {
        case .offset(let offset):
            passes += 1
            if offset <= place.end + 0.5 {
                move(scroll, to: offset)
                done = true
            } else if passes >= Self.growth {
                done = true
            }
        case .anyRow, .newest:
            if blank {
                // No row is displayed, so the view is past every row the stack has placed. They start again
                // further up.
                passes = 0
                move(scroll, to: max(place.offset - place.viewport, 0))
            } else if aim == .anyRow {
                done = true
            } else if settled {
                // One more pass confirms the place, because the stack can still move its rows in the pass after
                // a scroll.
                passes += 1
                done = done || passes > 1
            } else {
                passes = 0
                if !place.atEnd { move(scroll, to: place.end) }
            }
        }
        if done {
            self.aim = nil
        } else {
            update()
        }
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
