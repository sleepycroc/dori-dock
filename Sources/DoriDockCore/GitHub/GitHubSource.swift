import Foundation

public struct GitHubSource: Sendable {
    let profileId: String
    let paths: DockPaths
    let transport: (any GitHubTransport)?
    let omo: OmoClient

    public init(profileId: String, paths: DockPaths, transport: (any GitHubTransport)? = nil,
                omo: OmoClient = OmoClient()) {
        self.profileId = profileId
        self.paths = paths
        self.transport = transport
        self.omo = omo
    }

    private func profile() throws -> DoriProfile {
        let settings = SettingsStore(paths: paths, locations: .init())
        let config = try settings.load()
        try settings.validate(config)
        guard let profile = config.profiles.first(where: { $0.id == profileId }), profile.github != nil else {
            throw UsageError(message: "Connect GitHub for this profile first.")
        }
        return profile
    }

    typealias Handler = @Sendable (GitHubChange, ThreadService, SQLite) throws -> String?

    public func listen(now: @Sendable () -> Date = { Date() },
                       sleep: @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) async {
        var retry = 1
        while !Task.isCancelled {
            let delay: Int
            let started = now()
            do {
                try await pollOnce(now: started)
                retry = 1
                delay = 60
            } catch is CancellationError {
                return
            } catch GitHubError.rateLimited(let reset) {
                delay = Int(min(3600, max(60, Double(reset ?? 0) - started.timeIntervalSince1970)))
            } catch {
                delay = retry
                retry = min(retry * 2, 60)
            }
            do { try await sleep(delay) } catch { return }
        }
    }

    func pollOnce(now: Date, handle: Handler) async throws {
        let current = try profile()
        let rules = current.rules.filter { $0.enabled && $0.when.rawValue.hasPrefix("github.") }
        let origins = Set(rules.flatMap { $0.canonicalOrigins ?? [] })
        guard !origins.isEmpty else { return }
        let credentials = GitHubCredentialStore(paths: paths, profileId: profileId)
        guard let token = try credentials.load() else { throw GitHubCredentialStore.Failure.unavailable }
        let api = GitHubAPI(token: token, transport: transport)
        let service = try ThreadService(profile: current, paths: paths, omo: omo)
        try service.store.normalizeGitHubKeys()
        var failure: Error?
        for repo in origins.sorted() {
            let parts = repo.components(separatedBy: "/")
            guard parts.count == 2 else { continue }
            try Task.checkCancellation()
            guard try profile() == current, try credentials.load() == token else { return }
            do {
                let watch = GitHubWatch(repo: repo, rules: rules.filter { $0.canonicalOrigins?.contains(repo) == true })
                let cursor = try watch.cursor(in: service.store)
                let page = try await api.pulls(owner: parts[0], repo: parts[1], etag: cursor.etag)
                try Task.checkCancellation()
                guard try profile() == current, try credentials.load() == token else { return }
                switch page {
                case .notModified: continue
                case .items(let pulls, let etag):
                    try watch.apply(pulls, etag: etag, cursor: cursor, now: now, service: service, handle: handle)
                case .partial(let pulls, let skipped):
                    // Retry without a validator so a 304 cannot hide skipped items.
                    try watch.apply(pulls, etag: nil, cursor: cursor, now: now, service: service, handle: handle)
                    throw GitHubError.malformedPulls(skipped)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A missing or inaccessible repository must not starve the others.
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
    }
}

struct GitHubChange {
    let repo: String
    let pull: GitHubPull
    let kind: DockEventKind
    let rules: [DockRule]
    let threadId: String?
    let now: Date

    var key: String { "\(repo)#\(pull.number)" }
    var eventKey: String {
        let version = kind == .prOpened || kind == .prUpdated ? pull.head.sha : pull.updatedAt
        return "\(key):\(kind.rawValue):\(version)"
    }
}

private struct PullState: Codable {
    let state, headSha: String
    var merged, draft: Bool?
    var reviewers: Set<String>?

    init(_ pull: GitHubPull) {
        state = pull.state
        headSha = pull.head.sha
        merged = pull.merged
        draft = pull.draft
        reviewers = pull.requestedReviewers.map { Set($0.map(\.login)) }
    }

    mutating func retainMissingFields(from old: Self?) {
        merged = merged ?? old?.merged
        draft = draft ?? old?.draft
        reviewers = reviewers ?? old?.reviewers
    }

    func changes(from old: Self?) -> [DockEventKind] {
        var result: [DockEventKind] = []
        if state == "open", old?.state != "open" { result.append(.prOpened) }
        if let old, headSha != old.headSha { result.append(.prUpdated) }
        // A new pull can arrive with requests. On an existing pull, require a known baseline.
        if let reviewers, let prior = old == nil ? [] : old?.reviewers, !reviewers.isSubset(of: prior) {
            result.append(.prReviewRequested)
        }
        if merged == true, old == nil || old?.merged == false { result.append(.prMerged) }
        else if merged == false, state == "closed", old?.state != "closed" { result.append(.prClosed) }
        return result
    }
}

private struct GitHubWatch {
    let repo: String
    let rules: [DockRule]

    struct Cursor: Codable {
        let rules: Set<String>
        let generation: String
        let startedAt: Date?
    }

    typealias Snapshot = (generation: String?, etag: String?, first: Bool, startedAt: Date?)

    func cursor(in store: ThreadStore) throws -> Snapshot {
        let pairs = try store.readRows("""
            SELECT key,value FROM source_cursor WHERE source='github' AND key IN (?,?)
            """, [.text("watch:" + repo), .text("etag:" + repo)]) { ($0.text(0), $0.text(1)) }
        let raw = pairs.first { $0.0 == "watch:" + repo }?.1
        let last = try raw.map { try JSONDecoder().decode(Cursor.self, from: Data($0.utf8)) }
        let first = last?.rules.isDisjoint(with: rules.map(\.id)) ?? true
        let etag = pairs.first { $0.0 == "etag:" + repo }?.1
        return (raw, first || etag == "" ? nil : etag, first, first ? nil : last?.startedAt)
    }

    func apply(_ pulls: [GitHubPull], etag: String?, cursor: Snapshot, now: Date,
               service: ThreadService, handle: GitHubSource.Handler) throws {
        for pull in pulls {
            try Task.checkCancellation()
            let key = "\(repo)#\(pull.number)"
            try service.store.transaction { db in
                // Another process may have committed a newer page during the HTTP request.
                guard try db.githubCursor("watch:" + repo) == cursor.generation else { return false }
                let link = try db.query("SELECT thread_id,state FROM source_links WHERE source='github' AND key=?",
                                        [.text(key)]) { ($0.text(0), $0.text(1)) }.first
                var thread = link?.0
                // v8 requires a real thread for a link. Keep silent baselines out of the sidebar.
                let raw = try link?.1 ?? db.githubCursor("baseline:" + key)
                let old = try raw.map { try JSONDecoder().decode(PullState.self, from: Data($0.utf8)) }
                var changed = false
                let previous = cursor.first ? nil : old
                var state = PullState(pull)
                for kind in state.changes(from: previous) {
                    // First sight in the updated window is not necessarily a new opening.
                    let eligible = previous == nil || kind == .prOpened
                        ? rules.filter { ($0.createdAt ?? cursor.startedAt ?? now) < pull.creationDate }
                        : rules
                    guard !eligible.isEmpty, kind != .prOpened || eligible.contains(where: { $0.when == kind })
                    else { continue }
                    let change = GitHubChange(repo: repo, pull: pull, kind: kind, rules: eligible,
                                              threadId: thread, now: now)
                    guard try db.change("INSERT OR IGNORE INTO source_seen VALUES ('github',?)",
                                        [.text(change.eventKey)]) else { continue }
                    if let id = try handle(change, service, db) {
                        thread = id
                        changed = true
                    }
                }
                state.retainMissingFields(from: previous)
                let encoded = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
                if let thread {
                    _ = try db.change("""
                        INSERT INTO source_links(source,key,thread_id,state) VALUES ('github',?,?,?)
                        ON CONFLICT(source,key) DO UPDATE SET thread_id=excluded.thread_id,state=excluded.state
                        """, [.text(key), .text(thread), .text(encoded)])
                    if link == nil {
                        _ = try db.change("DELETE FROM source_cursor WHERE source='github' AND key=?",
                                          [.text("baseline:" + key)])
                    }
                } else {
                    try db.setGitHubCursor("baseline:" + key, encoded)
                }
                return changed
            }
        }
        try service.store.transaction { db in
            guard try db.githubCursor("watch:" + repo) == cursor.generation else { return false }
            let next = Cursor(rules: Set(rules.map(\.id)), generation: UUID().uuidString,
                              startedAt: cursor.startedAt ?? now)
            try db.setGitHubCursor("watch:" + repo, String(decoding: try JSONEncoder().encode(next), as: UTF8.self))
            try db.setGitHubCursor("etag:" + repo, etag ?? "")
            return false
        }
    }
}

extension SQLite {
    func githubCursor(_ key: String) throws -> String? {
        try query("SELECT value FROM source_cursor WHERE source='github' AND key=?", [.text(key)]) {
            $0.text(0)
        }.first ?? nil
    }

    func setGitHubCursor(_ key: String, _ value: String) throws {
        _ = try change("""
            INSERT INTO source_cursor VALUES ('github',?,?) ON CONFLICT(source,key) DO UPDATE SET value=excluded.value
            """, [.text(key), .text(value)])
    }
}
