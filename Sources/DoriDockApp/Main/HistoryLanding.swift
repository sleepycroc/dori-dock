import DoriDockCore
import SwiftUI

/// Brings the newest message of a lazy history to the bottom of its scroll view.
///
/// A lazy stack knows the frame of a row only while it displays that row. A scroll to any other row lands on an
/// estimate, which can stop short of the row or past the end of the history, where nothing is displayed. So at
/// most one request made here is estimated, on a stack that has shown nothing else yet, and every later one
/// targets a row the stack displays.
@MainActor
final class HistoryLanding {
    /// One scroll view and lazy stack. A thread gets a new one whenever its history is rebuilt.
    struct Identity: Hashable {
        let thread: String?
        let generation: Int
    }

    /// The history a landing acts on.
    struct Site {
        let identity: Identity
        let messages: [DockMessage]
        let proxy: ScrollViewProxy
        /// Replaces the scroll view and its lazy stack with new ones.
        let renew: () -> Void
        /// Updates the view as it is, which makes the lazy stack measure its content again.
        let refresh: () -> Void
    }

    /// What a displayed row reports about itself.
    struct Row: Equatable {
        let id: String
        let height: CGFloat
        /// Bottom edge within the history, for the newest row only.
        var end: CGFloat?
        /// Distance from that edge up to the bottom of the viewport, for the newest row only.
        var gap: CGFloat?
    }

    private struct Progress {
        /// Whether the stack has reported its rows since the landing began.
        var reported = false
        /// Row the latest request should bring into view. Until the stack displays it, that request has not been applied.
        var awaited: String?
        var page: (row: Int, offset: CGFloat, attempts: Int)?
        var finals = 0
        var reached = -1
        var jumped = false
        /// Whether the stack is still on the estimates the jump left it with.
        var settling = false
        var reaimed = false
        var returned = false
        /// How many times the landing has paged on from a row it had already paged past.
        var retreats = 0
        /// Whether the landing is waiting for the view to be updated.
        var refreshing = false
    }

    /// Height of the scroll view's visible area.
    var viewport: CGFloat = 0

    /// Beyond this many rows from the newest message, exact pages alone would take too long.
    private static let reach = 12
    /// How many times a request is made before the landing stops waiting for its result.
    private static let attempts = 3

    private var goal: String?
    /// The history being landed in. A history that is being torn down can still report after its replacement.
    private var identity: Identity?
    /// Whether the stack has displayed nothing but its first rows.
    private var fresh = false
    private var progress = Progress()
    private var displayed = Set<String>()
    private var heights: [String: CGFloat] = [:]
    /// How far the end of the newest row is above the bottom of the viewport, as last reported by that row.
    private var newestGap: (row: String, gap: CGFloat)?
    private var offset: CGFloat = 0
    /// Whether the reader has just scrolled down to the end of the content, which no landing has answered yet.
    private var arrived = false
    /// How many landings have begun at the end of the content since one last ended at the bottom.
    private var endLandings = 0
    private var site: Site?
    private var scheduled = false

    /// Starts bringing `newest` to the bottom, in place of any landing still under way.
    func land(on newest: String?, fresh: Bool, at site: Site) {
        goal = newest
        self.fresh = fresh
        progress = Progress()
        arrived = false
        if identity != site.identity {
            // Nothing measured in another scroll view says anything about this one.
            identity = site.identity
            displayed = []
            heights = [:]
            newestGap = nil
        }
        guard let newest else { return }
        if #available(macOS 15, *) {
            // Rows already on display show where the reader is. If the newest message is far from there,
            // this stack has been scrolled and would handle a jump unpredictably. A new one does not.
            if !fresh, let lowest = lowestDisplayed(in: site.messages), isFar(from: lowest, in: site.messages) {
                goal = nil
                site.renew()
                return
            }
            advance(at: site)
        } else {
            // Aiming at the top of the row does not depend on its estimated height.
            site.proxy.scrollTo(newest, anchor: .top)
        }
    }

    /// Whether `site` is the history this object was last asked to land in.
    func isCurrent(_ site: Site) -> Bool {
        site.identity == identity
    }

    /// Records the rows the stack displays after a layout pass and takes the next step of the landing.
    func rowsDisplayed(_ rows: [String], at site: Site) {
        guard isCurrent(site) else { return }
        displayed = Set(rows)
        progress.reported = true
        advance(at: site)
    }

    func scrolled(to offset: CGFloat, atEnd: Bool, at site: Site) {
        guard isCurrent(site) else { return }
        // Only a move down to the end asks for the newest message. Content that shrinks under a reader who is
        // scrolling up also leaves the view at the end, but with an offset that did not grow.
        if goal == nil { arrived = atEnd && offset > self.offset }
        self.offset = offset
        advance(at: site)
    }

    /// Takes the next step of a landing that waited for the view to be updated.
    func refreshed(at site: Site) {
        guard isCurrent(site) else { return }
        progress.refreshing = false
        advance(at: site)
    }

    func rowMeasured(_ row: Row, at site: Site) {
        heights[row.id] = row.height
        guard let gap = row.gap, isCurrent(site) else { return }
        newestGap = (row.id, gap)
        advance(at: site)
    }

    /// Finishes the landing where the system cannot report the displayed rows.
    func appeared(_ row: String, at site: Site) {
        guard #unavailable(macOS 15), row == goal, isCurrent(site) else { return }
        goal = nil
        site.proxy.scrollTo(row, anchor: .bottom)
    }

    private func advance(at site: Site) {
        guard goal != nil || arrived else { return }
        self.site = site
        guard !scheduled else { return }
        scheduled = true
        // One decision per layout pass, made after everything in that pass has reported.
        Task { @MainActor in
            self.scheduled = false
            self.decide()
        }
    }

    private func decide() {
        guard let site, let newest = site.messages.last?.id else { return }
        if goal == nil, arrived {
            arrived = false
            // The end of the scroll view is where the newest message belongs, but the stack can report a height
            // that ends on older rows. A reader who scrolls to that end has asked for the newest message.
            let settled = gap(of: newest).map { abs($0) <= 1 } ?? false
            guard !settled, endLandings < Self.attempts else { return }
            endLandings += 1
            goal = newest
            fresh = false
            progress = Progress()
            progress.reported = true
            if !displayed.contains(newest) {
                // No request can scroll past the reported end. An update of the view makes the stack measure its
                // content again, which puts the rows beyond that end back in reach.
                progress.refreshing = true
                return site.refresh()
            }
        }
        guard let goal, goal == newest, !progress.refreshing else { return }
        let messages = site.messages
        let lowest = lowestDisplayed(in: messages)
        if let awaited = progress.awaited {
            // No row at all means the request went past the end. Rows above the one the page began at mean that
            // the stack threw the view back, and the landing goes on from there. Any other row means that the
            // request has not been applied yet, or that it went too far, which the stack undoes in a later pass.
            // Rows the request skipped say nothing about where the view will rest, even with the newest in place.
            let thrownBack = lowest.flatMap { lowest in progress.page.map { lowest < $0.row } } ?? false
            guard displayed.contains(awaited) || lowest == nil || thrownBack else { return repeatPage(at: site) }
            progress.awaited = nil
            progress.page = nil
        }
        if displayed.contains(goal) {
            // A displayed row has a measured frame, so this request is exact, but an earlier one can still overtake
            // it. The landing ends once the row itself reports its end at the bottom of the viewport.
            let aligned = gap(of: goal).map { abs($0) <= 0.5 } ?? false
            guard !aligned, progress.finals < Self.attempts else {
                self.goal = nil
                if aligned { endLandings = 0 }
                return
            }
            progress.finals += 1
            site.proxy.scrollTo(goal, anchor: .bottom)
            return
        }
        guard let lowest else { return recover(toward: goal, at: site) }
        let far = isFar(from: lowest, in: messages)
        if far, !fresh {
            self.goal = nil
            site.renew()
        } else if far, !progress.jumped {
            progress.jumped = true
            progress.settling = true
            progress.reached = max(progress.reached, lowest)
            site.proxy.scrollTo(goal, anchor: .top)
        } else if progress.settling {
            // The next request after a jump makes the stack estimate every row again. Pinning a displayed row
            // to the top takes that change before any page depends on a frame.
            progress.settling = false
            progress.awaited = messages[lowest].id
            site.proxy.scrollTo(messages[lowest].id, anchor: .top)
        } else if lowest > progress.reached {
            progress.reached = lowest
            page(past: lowest, attempt: 0, at: site)
        } else if progress.retreats < Self.attempts {
            // A request can leave the view on a row the landing has already paged past, with the newest row out
            // of view again. The landing pages on from there, and it never ends while that row is not displayed.
            progress.retreats += 1
            page(past: lowest, attempt: 0, at: site)
        }
    }

    /// How far the end of `row` is above the bottom of the viewport, if the row is displayed and has reported it.
    private func gap(of row: String) -> CGFloat? {
        guard displayed.contains(row), let newestGap, newestGap.row == row else { return nil }
        return newestGap.gap
    }

    private func lowestDisplayed(in messages: [DockMessage]) -> Int? {
        messages.indices.last { displayed.contains(messages[$0].id) }
    }

    private func isFar(from row: Int, in messages: [DockMessage]) -> Bool {
        messages.count - 1 - row > Self.reach
    }

    /// Scrolls so that the rows after a displayed row fill the viewport.
    private func page(past index: Int, attempt: Int, at site: Site) {
        let row = site.messages[index].id
        let next = site.messages[index + 1].id
        progress.awaited = next
        guard let height = heights[row], abs(height - viewport) > 1 else {
            return site.proxy.scrollTo(next, anchor: .top)
        }
        progress.page = (index, offset, attempt)
        // An anchor of y puts the row's top `y * (height - viewport)` above the viewport's. This one leaves the last
        // point of the row in view, because a request that would hide its own target is not carried out.
        site.proxy.scrollTo(row, anchor: UnitPoint(x: 0.5, y: (height - 1) / (height - viewport)))
    }

    /// Asks for the latest page again if the view moved without reaching the awaited row, which means
    /// that an earlier request overtook it.
    private func repeatPage(at site: Site) {
        guard let page = progress.page, page.attempts < Self.attempts, abs(offset - page.offset) > 0.5,
              displayed.contains(site.messages[page.row].id) else { return }
        self.page(past: page.row, attempt: page.attempts + 1, at: site)
    }

    /// Nothing is displayed, so the latest request went past the real end of the history.
    private func recover(toward goal: String, at site: Site) {
        // Until a report arrives for this landing, an empty set only means that nothing has reported yet.
        guard progress.reported else { return }
        if !progress.reaimed {
            // The stack has just measured the rows it overshot, so aiming at the newest one again is exact.
            progress.reaimed = true
            site.proxy.scrollTo(goal, anchor: .bottom)
        } else if !progress.returned {
            // Start over from the last row a page began at, or from the first row.
            progress.returned = true
            let origin = max(progress.reached, 0)
            progress.reached = origin - 1
            site.proxy.scrollTo(site.messages[origin].id, anchor: .top)
        }
    }
}

private struct HistoryScroll: Equatable {
    let offset: CGFloat
    /// Whether the offset shows the end of the content.
    let atEnd: Bool
}

extension View {
    /// Reports what a scroll view displays after each layout pass: the rows of its scroll target layout, its
    /// vertical offset, and whether that offset shows the end of its content.
    @ViewBuilder
    func onHistoryChange(
        rows: @escaping ([String]) -> Void, scroll: @escaping (_ offset: CGFloat, _ atEnd: Bool) -> Void
    ) -> some View {
        if #available(macOS 15, *) {
            // The threshold is a fraction of the row, and a row taller than the viewport only ever shows a small one.
            onScrollTargetVisibilityChange(idType: String.self, threshold: 0.001, rows)
                .onScrollGeometryChange(for: HistoryScroll.self) { geometry in
                    let end = geometry.contentSize.height - geometry.containerSize.height
                    return HistoryScroll(offset: geometry.contentOffset.y, atEnd: geometry.contentOffset.y >= end - 1)
                } action: { _, new in
                    scroll(new.offset, new.atEnd)
                }
        } else {
            self
        }
    }
}
