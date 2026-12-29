import Foundation

extension GitHubSource {
    public func pollOnce(now: Date = Date()) async throws {
        try await pollOnce(now: now) { change, service, db in
            try change.record(profileId: profileId, service: service, db: db)
        }
    }
}

private extension GitHubChange {
    struct Facts: Encodable {
        let kind: DockEventKind
        let repo: String
        let number: Int
        let url, author, headSha: String
    }

    func record(profileId: String, service: ThreadService, db: SQLite) throws -> String? {
        let author = SlackContent.redacted(pull.user?.login ?? "unknown")
        let url = SlackContent.redacted(pull.htmlUrl)
        let event = SourceEvent(source: .github, kind: kind, senderId: author, senderName: author,
                                isOwner: false, isBot: author.hasSuffix("[bot]"), container: repo,
                                item: String(pull.number), url: url, requester: .none, text: pull.title)
        let watch = try db.githubCursor("following:" + key)
        let matching = rules.filter { rule in
            if rule.matches(event) { return true }
            guard rule.id == watch, rule.action == .watch else { return false }
            var continuation = event
            continuation.kind = rule.when
            return rule.matches(continuation)
        }
        let resolution = RuleResolution(defaults: [], matching: matching, baseline: .workNow)
        guard let rule = matching.first(where: { $0.action == resolution.action }) else { return nil }
        let deliver = rule.action != .notifyOnly && rule.action != .todo
        let status: ThreadStatus = deliver ? .working : .waiting
        let placement: ThreadPlacement = resolution.placement == .slackDori && rule.action != .todo ? .slackDori : .main
        let continuing = matching.contains { $0.id == watch && $0.action == .watch }
        let id: String
        if let threadId, continuing || resolution.placement != .newConversation {
            id = threadId
            let retainPlacement = resolution.placement == .original && rule.action != .todo
            _ = try db.change("""
                UPDATE threads SET status=?,finished_at=NULL,placement=coalesce(?,placement) WHERE id=?
                """, [.text(status.rawValue), .text(retainPlacement ? nil : placement.rawValue), .text(id)])
        } else {
            id = UUID().uuidString
            _ = try db.change("""
                INSERT INTO threads(id,title,status,created_at,updated_at,placement,source)
                VALUES (?,?,?,?,?,?,'github')
                """, [.text(id), .text(key), .text(status.rawValue), .date(now), .date(now), .text(placement.rawValue)])
            try ThreadStore.insertLabels(["source:github", "repo:" + repo], for: id, in: db)
        }
        if rule.action == .watch { try db.setGitHubCursor("following:" + key, rule.id) }
        let text = "\(kind.rawValue) \(key) by \(author): \(url)"
        let message = DockMessage(id: "github:\(profileId):\(eventKey)", threadId: id, role: .dori,
                                  text: text, source: .github, createdAt: now)
        let policy = String(decoding: try JSONEncoder().encode(resolution), as: UTF8.self)
        _ = try db.change("""
            INSERT INTO messages(id,thread_id,role,text,source,created_at,evidence,requester_thread,block_rules)
            VALUES (?,?,'dori',?,'github',?,'[]',NULL,?)
            """, [.text(message.id), .text(id), .text(text), .date(now), .text(policy)])
        if let notice = resolution.conflict {
            _ = try db.change("""
                INSERT INTO messages(id,thread_id,role,text,source,created_at,evidence)
                VALUES (?,?,'system',?,'github',?,'[]')
                """, [.text(message.id + ":conflict"), .text(id), .text(notice), .date(now)])
        }
        if rule.action == .todo {
            _ = try db.change("""
                INSERT INTO block_todos(id,thread_id,text,status,created_at) VALUES (?,?,?,'open',?)
                """, [.text(UUID().uuidString), .text(id), .text(text), .date(now)])
        }
        if deliver {
            let facts = Facts(kind: kind, repo: repo, number: pull.number, url: url, author: author,
                              headSha: SlackContent.redacted(pull.head.sha))
            let line = try InboundLine(doriId: profileId, message: message, event: event, rule: rule, facts: facts)
            try service.deliver(line, message: message, journal: nil)
        }
        return id
    }
}
