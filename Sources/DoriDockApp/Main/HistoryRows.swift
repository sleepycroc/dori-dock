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

    /// Distance between two rows.
    var spacing: CGFloat = 0
    private var order: [String] = []
    private var places: [String: Int] = [:]
    private(set) var displayed = Set<String>()
    private var reports: [String: Report] = [:]

    var newest: String? { order.last }

    mutating func list(_ rows: [String]) {
        order = rows
        places = Dictionary(zip(rows, rows.indices)) { first, _ in first }
    }

    mutating func display(_ rows: some Sequence<String>) {
        displayed = Set(rows)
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
            top += near < place ? height + spacing : -(height + spacing)
        }
        return top
    }
}
