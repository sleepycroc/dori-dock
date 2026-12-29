import Foundation

extension DockBlocks {
    public static let defaultViews: [DockView] = [
        .init(id: "main", name: "My conversations", filter: .init(placements: [.main])),
        .init(id: "slackDori", name: "Slack Dori", filter: .init(placements: [.slackDori])),
        .init(id: "working", name: "In progress", filter: .init(placements: [.main], statuses: ["working"])),
        .init(id: "waiting", name: "Waiting", filter: .init(placements: [.main], statuses: ["waiting"])),
        .init(id: "done", name: "Done", filter: .init(placements: [.main], statuses: ["done"])),
    ]

    public var effectiveViews: [DockView] { views ?? Self.defaultViews }

    public func effectiveStatus(of thread: DockThread) -> String {
        if let id = thread.customStatus, statuses.contains(where: { $0.id == id }) { return "custom:" + id }
        return thread.status.rawValue
    }

    public func threads(in view: DockView, threads: [DockThread], now: Date = Date())
        -> [(group: String?, threads: [DockThread])] {
        let filter = view.filter
        let cutoff = filter.lastDays.map { now.addingTimeInterval(-Double($0) * 86_400) }
        let matches = threads.filter { thread in
            guard filter.placements?.contains(thread.placement) != false,
                  filter.sources?.contains(thread.source) != false,
                  filter.statuses?.contains(effectiveStatus(of: thread)) != false,
                  cutoff.map({ thread.updatedAt >= $0 }) != false else { return false }
            return filter.labels?.contains { pattern in
                thread.labels.contains { pattern.hasSuffix(":") ? $0.hasPrefix(pattern) : $0 == pattern }
            } ?? true
        }
        guard let prefix = view.groupByLabelPrefix, !prefix.isEmpty else { return [(nil, matches)] }
        var groups: [String: [DockThread]] = [:]
        var other: [DockThread] = []
        for thread in matches {
            let labels = Set(thread.labels.filter { $0.hasPrefix(prefix) && $0 != prefix })
            if labels.isEmpty { other.append(thread) }
            for label in labels { groups[String(label.dropFirst(prefix.count)), default: []].append(thread) }
        }
        var result: [(String?, [DockThread])] = groups.keys.sorted().map { ($0, groups[$0] ?? []) }
        if !other.isEmpty { result.append(("Other", other)) }
        return result
    }
}
