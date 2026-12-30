import DoriDockCore
import SwiftUI

/// A history too long to lay out whole. Its rows are created as they scroll into view, and a `HistoryLanding`
/// brings the newest one to the bottom.
struct LazyHistory: View {
    let profile: DoriProfile
    let messages: [DockMessage]
    let compact: Bool
    var requesterName: String? = nil
    let openURL: (URL) -> Void

    private enum Space { case history }

    @State private var landing = HistoryLanding()
    /// Bottom edge of the newest row within the history, while that row is displayed.
    @State private var end: CGFloat?
    /// Counts the updates a landing has asked for, which change nothing else in the view.
    @State private var updates = 0

    var body: some View {
        let padding: CGFloat = compact ? 12 : 20
        let spacing: CGFloat = compact ? 10 : 14
        let newest = messages.last?.id
        ScrollView {
            StableWidth(end: end) {
                LazyVStack(alignment: .leading, spacing: spacing) {
                    ForEach(messages) { message in
                        MessageRow(profile: profile, message: message, compact: compact,
                                   requesterName: requesterName, openURL: openURL)
                            .equatable()
                            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                width - 2 * padding
                            }
                            // The newest row carries the bottom padding, so its own end is the end of the history.
                            .padding(.bottom, message.id == newest ? padding : 0)
                            .onGeometryChange(for: HistoryRows.Report.self) { geometry in
                                let frame = geometry.frame(in: .named(Space.history))
                                var report = HistoryRows.Report(id: message.id, top: frame.minY, height: frame.height)
                                if message.id == newest {
                                    report.gap = geometry.bounds(of: .scrollView).map { $0.maxY - frame.height }
                                }
                                return report
                            } action: { report in
                                landing.measured(report)
                                // Only a report of the displayed rows can say when this edge stops being current.
                                if #available(macOS 15, *), report.id == newest { end = report.top + report.height }
                            }
                            .id(message.id)
                            .onAppear { landing.appeared(message.id) }
                            .onDisappear { landing.disappeared(message.id) }
                    }
                }
                .scrollTargetLayout()
                .coordinateSpace(.named(Space.history))
            }
            .padding([.horizontal, .top], padding)
            .background { HistoryDragSurface() }
            .background(alignment: .top) {
                ScrollViewFinder { landing.attach($0) } scrolled: { landing.scrolled() }
                    .frame(width: 0, height: 0)
            }
        }
        .onDisplayedRowsChange { rows in
            if let newest, !rows.contains(newest) { end = nil }
            landing.rowsDisplayed(rows)
        }
        .onChange(of: updates) { landing.updated() }
        .onChange(of: newest, initial: true) { _, newest in
            end = nil
            landing.land(on: messages.map(\.id), in: HistoryRows.Layout(inset: padding, spacing: spacing)) {
                updates &+= 1
            }
        }
    }
}

private extension View {
    /// Reports the rows of a scroll target layout that a scroll view displays after each layout pass.
    @ViewBuilder
    func onDisplayedRowsChange(_ action: @escaping ([String]) -> Void) -> some View {
        if #available(macOS 15, *) {
            // The threshold is a fraction of the row, and a row taller than the viewport only ever shows a small one.
            onScrollTargetVisibilityChange(idType: String.self, threshold: 0.001, action)
        } else {
            self
        }
    }
}
