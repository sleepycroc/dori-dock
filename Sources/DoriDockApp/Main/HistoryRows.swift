import CoreGraphics

/// What a lazy stack has told about its rows: their order, the ones it displays, and where it last put each one.
struct HistoryRows {
    /// What a row reports about itself while the stack lays it out.
    struct Report: Equatable {
        let id: String
        /// Top edge within the history.
        let top: CGFloat
        let height: CGFloat
        /// Distance from the bottom edge up to the bottom of the viewport, for the newest row only.
        var gap: CGFloat?
    }

    /// How the stack sits in the history.
    struct Layout {
        /// Distance from the top of the history down to the first row.
        var inset: CGFloat = 0
        /// Distance between two rows.
        var spacing: CGFloat = 0
    }

    var layout = Layout()
    private var order: [String] = []
    private var places: [String: Int] = [:]
    private(set) var displayed = Set<String>()
    /// The rows the stack has laid out. Those on display are among them, but the list of those can miss one.
    private var laidOut = Set<String>()
    private var reports: [String: Report] = [:]

    var newest: String? { order.last }

    mutating func list(_ rows: [String]) {
        order = rows
        places = Dictionary(zip(rows, rows.indices)) { first, _ in first }
    }

    mutating func display(_ rows: some Sequence<String>) {
        displayed = Set(rows)
    }

    mutating func layOut(_ row: String) {
        laidOut.insert(row)
    }

    mutating func discard(_ row: String) {
        laidOut.remove(row)
    }

    mutating func show(_ row: String) {
        displayed.insert(row)
    }

    mutating func hide(_ row: String) {
        displayed.remove(row)
    }

    mutating func record(_ report: Report) {
        reports[report.id] = report
    }

    /// What a row on display last reported.
    func report(of row: String) -> Report? {
        displayed.contains(row) ? reports[row] : nil
    }

    /// Top edges of the rows on display, from the first one down.
    var tops: [(row: String, top: CGFloat)] {
        displayed.compactMap { row in places[row].flatMap { place in reports[row].map { (place, row, $0.top) } } }
            .sorted { $0.0 < $1.0 }
            .map { ($0.1, $0.2) }
    }

    /// Where the top edge of a row is: as reported if the row is on display, and otherwise counted from the nearest
    /// row that is, through the heights that the rows between them last reported. Unknown if one never reported.
    func top(of row: String) -> CGFloat? {
        guard let place = places[row],
              let near = displayed.compactMap({ places[$0] }).min(by: { abs($0 - place) < abs($1 - place) }),
              var top = reports[order[near]]?.top else { return nil }
        for between in min(near, place)..<max(near, place) {
            guard let height = reports[order[between]]?.height else { return nil }
            top += near < place ? height + layout.spacing : -(height + layout.spacing)
        }
        return top
    }

    /// The longest stretch of `span`, a part of the history, that the rows the stack has laid out leave open
    /// although other rows belong there. Between two rows that is their spacing.
    func uncovered(in span: Range<CGFloat>) -> CGFloat {
        let present = laidOut.union(displayed).compactMap { row -> (place: Int, top: CGFloat, bottom: CGFloat)? in
            guard let place = places[row], let report = reports[row] else { return nil }
            return (place, layout.inset + report.top, layout.inset + report.top + report.height)
        }.sorted { $0.place < $1.place }
        guard let first = present.first, let last = present.last else { return 0 }
        // Nothing belongs above the first row of all, or below the last.
        var edge = first.place == 0 ? first.top : span.lowerBound
        var longest: CGFloat = 0
        for row in present {
            longest = max(longest, min(row.top, span.upperBound) - edge)
            edge = max(edge, row.bottom)
        }
        return last.place == order.count - 1 ? longest : max(longest, span.upperBound - edge)
    }
}
