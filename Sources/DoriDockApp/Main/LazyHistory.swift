import DoriDockCore
import SwiftUI

/// A history too long to lay out whole. Its rows are created as they scroll into view, and a `HistoryLanding`
/// brings the newest one to the bottom.
struct LazyHistory: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    let compact: Bool

    private enum Space { case history }

    @State private var landing = HistoryLanding()
    /// Bottom edge of the newest row within the history, while that row is displayed.
    @State private var end: CGFloat?
    /// Counts the scroll views built for this thread.
    @State private var generation = 0
    /// Counts the updates a landing has asked for, which change nothing else in the view.
    @State private var refreshes = 0

    var body: some View {
        let padding: CGFloat = compact ? 12 : 20
        let newest = messages.last?.id
        let identity = HistoryLanding.Identity(thread: messages.first?.threadId, generation: generation)
        ScrollViewReader { proxy in
            let site = HistoryLanding.Site(identity: identity, messages: messages, proxy: proxy,
                                           renew: { generation += 1 }, refresh: { refreshes += 1 })
            ScrollView {
                StableWidth(end: end) {
                    LazyVStack(alignment: .leading, spacing: compact ? 10 : 14) {
                        ForEach(messages) { message in
                            MessageRow(profile: profile, message: message, compact: compact)
                                .equatable()
                                .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                    width - 2 * padding
                                }
                                // The newest row carries the bottom padding, so its own end is the end of the history.
                                .padding(.bottom, message.id == newest ? padding : 0)
                                .onGeometryChange(for: HistoryLanding.Row.self) { geometry in
                                    var row = HistoryLanding.Row(id: message.id, height: geometry.size.height)
                                    if message.id == newest {
                                        row.end = geometry.frame(in: .named(Space.history)).maxY
                                        row.gap = geometry.bounds(of: .scrollView).map { $0.maxY - row.height }
                                    }
                                    return row
                                } action: { row in
                                    landing.rowMeasured(row, at: site)
                                    // Only a report of the displayed rows can say when this edge stops being current.
                                    if #available(macOS 15, *), let edge = row.end, landing.isCurrent(site) { end = edge }
                                }
                                .id(message.id)
                                .onAppear { landing.appeared(message.id, at: site) }
                        }
                    }
                    .scrollTargetLayout()
                    .coordinateSpace(.named(Space.history))
                }
                .padding([.horizontal, .top], padding)
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { landing.viewport = $0 }
            .onHistoryChange { rows in
                if let newest, !rows.contains(newest) { end = nil }
                landing.rowsDisplayed(rows, at: site)
            } scroll: { offset, atEnd in
                landing.scrolled(to: offset, atEnd: atEnd, at: site)
            }
            .onChange(of: refreshes) { landing.refreshed(at: site) }
            .onChange(of: newest, initial: true) { previous, newest in
                end = nil
                // The first call reports the value the view appeared with as both of its arguments.
                landing.land(on: newest, fresh: previous == newest, at: site)
            }
        }
        // A lazy stack misplaces rows for a while after its whole content is swapped, so each thread gets its own.
        .id(identity)
    }
}
