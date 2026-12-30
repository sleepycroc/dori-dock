import Foundation

private extension SlackThread {
    var apiSenderName: String? {
        // Stored labels can fall back to a member or bot ID, even after a rename.
        let label = senderSubtitleLabel
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !SlackRequestPolicy.isRequesterID(name) else { return nil }
        return label
    }
}

extension APIOutput {
    static func views(_ blocks: DockBlocks, threads: [DockThread]) -> [[String: Any]] {
        let now = Date()
        return blocks.effectiveViews.map { view in
            let groups = blocks.threads(in: view, threads: threads, now: now)
                .filter { !$0.threads.isEmpty }
                .map { group -> [String: Any] in
                    ["id": group.group ?? "__ungrouped__", "title": group.group as Any,
                     "threadIds": group.threads.map(\.id)]
                }
            return ["id": view.id, "name": view.name, "groups": groups,
                    "builtin": DockBlocks.defaultViews.contains { $0.id == view.id }]
        }
    }

    struct Rows {
        private let blocks: DockBlocks
        private let links: [String: SlackThread]
        private let routes: [String: SlackVia]
        private let linked: Set<String>
        private let counts: [String: Int]

        init(_ app: ThreadService, threads: [DockThread]) throws {
            blocks = app.blocks
            links = Dictionary(uniqueKeysWithValues: try app.store.slackThreads().map { ($0.threadId, $0) })
            routes = try app.store.slackThreadRoutes()
            linked = try app.store.slackLinked(threadIds: threads.map(\.id))
            counts = try app.store.openSlackTodoCounts()
        }

        func thread(_ thread: DockThread) -> [String: Any] {
            var fields = APIOutput.thread(thread)
            let slack = links[thread.id]
            let custom = blocks.statuses.first { $0.id == thread.customStatus }
            fields["slackSenderName"] = slack?.apiSenderName as Any
            fields["slackChannelName"] = slack?.channelLabel as Any
            fields["slackOwnerMention"] = slack?.showsOwnerMention(via: routes[thread.id]) == true
            fields["slackLinked"] = linked.contains(thread.id)
            fields["openTodoCount"] = slack?.origin == .request ? counts[thread.id, default: 0] : 0
            fields["customStatusLabel"] = custom?.name as Any
            fields["customStatusColor"] = custom.map { _ in "purple" } as Any
            return fields
        }
    }
}
