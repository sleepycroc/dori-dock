import Foundation

public enum ThreadServiceError: Error, Equatable {
    case emptyText
    case invalidThread(String)
}

public enum ThreadSyncIssue: Sendable, Equatable {
    case registry(reason: String)
    case lane(key: String, reason: String)
    case journal(threadId: String, error: JournalError)
}

public struct PillState: Sendable, Equatable {
    public let runningCount: Int
    public let finishedSinceLastSeen: Bool
}

/// Profile-scoped operations shared by the app and the hook CLI.
public struct ThreadService: Sendable {
    public let store: ThreadStore
    private let profile: DoriProfile
    var blocks: DockBlocks { profile.blocks ?? DockBlocks() }
    private let locations: ProfileLocations
    private let writer: InboundWriter
    private let directory: URL
    private let files: AttachmentStore
    private let omo: OmoClient
    private let now: @Sendable () -> Date
    private let makeId: @Sendable () -> String

    public init(
        profile: DoriProfile, paths: DockPaths = DockPaths(), locations: ProfileLocations = .init(),
        omo: OmoClient = OmoClient(),
        now: @escaping @Sendable () -> Date = { Date() },
        makeId: @escaping @Sendable () -> String = { UUID().uuidString }
    ) throws {
        self.profile = profile
        self.locations = locations
        self.omo = omo
        self.now = now
        self.makeId = makeId
        store = try ThreadStore(profileId: profile.id, paths: paths)
        writer = InboundWriter(paths: paths)
        directory = paths.profileDirectory(profile.id)
        files = try AttachmentStore(paths: paths, profileId: profile.id)
    }

    private func bareId(_ reference: String) throws -> String {
        let id = reference.hasPrefix("dock:") ? String(reference.dropFirst(5)) : reference
        guard id.wholeMatch(of: /[A-Za-z0-9_-][A-Za-z0-9_.-]*/) != nil else {
            throw ThreadServiceError.invalidThread(reference)
        }
        return id
    }

    func requireThread(_ reference: String) throws -> DockThread {
        let id = try bareId(reference)
        guard let thread = try store.thread(id: id) else { throw ThreadStoreError.missingThread(id) }
        return thread
    }

    /// Returns the bare thread ID. Supply rawInput when the owner edited a draft.
    @discardableResult
    public func send(
        text: String, source: InputSource, threadId: String? = nil, rawInput: String? = nil,
        attachments: [PendingAttachment] = [], messageId: String? = nil
    ) throws -> String {
        guard !attachments.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ThreadServiceError.emptyText
        }
        let journal = try messageId.map { try SendJournal(directory: directory, id: $0) }
        return try withExtendedLifetime(journal) {
            if let journal, let existing = try store.threadForMessage(journal.id) { return existing }
            if let journal, let pending = try journal.load() {
                if let append = pending.inbound {
                    try writer.recover(append, profileId: profile.id) { offset in
                        try journal.save(pending.message, inbound: .init(offset: offset, bytes: append.bytes))
                    }
                }
                return try journal.record(pending.message, in: store)
            }
            let date = now()
            let thread = try threadId.map(requireThread)
                ?? journal.flatMap { try store.thread(id: $0.id) }
                ?? DockThread(id: journal?.id ?? makeId(), createdAt: date, updatedAt: date)
            let message = try files.withCopies(attachments) { copies in
                let body = copies.isEmpty ? text : AttachmentStore.messageText(typed: text, attachments: copies)
                let message = DockMessage(
                    id: journal?.id ?? makeId(), threadId: thread.id, role: .owner, text: body,
                    rawInput: rawInput ?? text, source: source, createdAt: date
                )
                let line = InboundLine(
                    doriId: profile.id, message: message, lane: thread.lane, typed: text,
                    needsTitle: thread.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
                )
                do { try deliver(line, message: message, journal: journal) }
                catch {
                    try journal?.clear()
                    throw error
                }
                return message
            }
            if let journal { return try journal.record(message, in: store) }
            if threadId == nil { try store.createThread(thread) }
            try store.appendMessage(message)
            if thread.status != .working {
                try store.updateStatus(id: thread.id, status: .working, at: date)
            }
            return thread.id
        }
    }

    func deliver(_ line: InboundLine, message: DockMessage, journal: SendJournal?) throws {
        switch profile.delivery {
        case .inboundFile:
            guard let journal else { return try writer.append(line) }
            try writer.append(line) { offset, bytes in
                try journal.save(message, inbound: .init(offset: offset, bytes: bytes))
            }
        case .omoThread(let target, let environment):
            // An interrupted omo call has no local receipt to query. Never dispatch it twice.
            try journal?.save(message, inbound: nil)
            try omo.send(
                line.encoded(), to: target, idempotencyKey: message.id,
                environment: environment
            )
        }
    }

    public func reply(threadId: String, text: String, laneKey: String? = nil) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ThreadServiceError.emptyText
        }
        let status = ThreadStatusMapper.status(laneStatus: nil, lastReportKind: nil, lastMessageRole: .dori)
        try receive(threadId, text: text, laneKey: laneKey, status: status)
    }

    public func done(threadId: String, text: String? = nil, laneKey: String? = nil) throws {
        try receive(threadId, text: text, laneKey: laneKey, status: .done)
    }

    private func receive(_ reference: String, text: String?, laneKey: String?, status: ThreadStatus) throws {
        let id = try bareId(reference)
        let date = now()
        let link = laneKey.map { LaneLink(laneKey: $0) }
        if let thread = try store.thread(id: id) {
            if let link, link.laneKey != thread.lane?.laneKey {
                try store.updateLane(id: id, lane: link, at: date)
            }
            if thread.status != status {
                try store.updateStatus(id: id, status: status, at: date)
            }
        } else {
            // A hook can be the first event in a Dori-initiated conversation.
            try store.createThread(DockThread(
                id: id, status: status, createdAt: date, updatedAt: date, lane: link,
                finishedAt: status == .done ? date : nil
            ))
        }
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let body = try store.slackThread(threadId: id) == nil ? text : SlackContent.redacted(text)
            try store.appendMessage(DockMessage(
                id: makeId(), threadId: id, role: .dori, text: body, source: .cli,
                createdAt: date, laneKey: laneKey
            ))
        }
    }

    public func rename(threadId: String, title: String) throws {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ThreadServiceError.emptyText
        }
        let id = try bareId(threadId)
        let date = now()
        try store.updateTitle(id: id, title: title, at: date)
        try store.appendMessage(DockMessage(
            id: makeId(), threadId: id, role: .system, text: "Dori named this thread \"\(title)\"",
            source: .cli, createdAt: date
        ))
    }

    /// The latest messages, oldest first. Reading them does not mark the thread seen.
    public func history(threadId: String, limit: Int) throws -> [DockMessage] {
        try store.messages(threadId: requireThread(threadId).id).suffix(limit)
    }

    public func markSeen(threadId: String) throws {
        try store.markSeen(id: bareId(threadId), at: now())
    }

    public func pillState() throws -> PillState {
        let threads = try store.threads()
        return PillState(
            runningCount: threads.filter { $0.status == .working }.count,
            finishedSinceLastSeen: threads.contains(where: \.hasUnseenFinish)
        )
    }

    /// Unlinked conversations keep their send/reply/done state, including a textless done.
    @discardableResult
    public func sync() throws -> [ThreadSyncIssue] {
        let reader = try DoriStateReader(profile: profile, locations: locations)
        var issues: [ThreadSyncIssue] = []
        var lanes: [String: [LaneRecord]] = [:]
        for result in reader.lanes() {
            switch result {
            case .registryUnavailable(let reason):
                issues.append(.registry(reason: reason))
            case .unreadable(let key, let reason):
                issues.append(.lane(key: key, reason: reason))
            case .record(let lane):
                guard lane.thread.hasPrefix("dock:") else { continue }
                guard let id = try? bareId(lane.thread) else {
                    issues.append(.lane(key: lane.key, reason: "Invalid dock thread reference: \(lane.thread)"))
                    continue
                }
                lanes[id, default: []].append(lane)
            }
        }

        let date = now()
        for id in lanes.keys.sorted() {
            // Import all journals, but only the newest lane owns the single link and status.
            guard let records = lanes[id], let current = records.max(by: { $0.openedAt < $1.openedAt }) else {
                continue
            }
            var currentStatus: ThreadStatus?
            let existing = try store.ensureThread(DockThread(id: id, createdAt: date, updatedAt: date))
            for lane in records {
                switch reader.reports(laneKey: lane.key) {
                case .failure(let error):
                    issues.append(.journal(threadId: id, error: error))
                case .success(let reports):
                    try importReports(reports, lane: lane, threadId: id)
                    if lane.key == current.key {
                        currentStatus = ThreadStatusMapper.status(
                            laneStatus: current.status, lastReportKind: reports.last?.kind
                        )
                    }
                }
                if let evidence = lane.claim?.evidence, !evidence.isEmpty {
                    // A claim can arrive after its reports have already been imported.
                    try store.appendMessage(DockMessage(
                        id: "claim:\(lane.key):\(evidence)", threadId: id, role: .lane,
                        text: "Claim evidence", source: .cli, createdAt: date,
                        laneKey: lane.key, evidence: [evidence]
                    ))
                }
            }
            let link = LaneLink(laneKey: current.key, laneStatus: current.status.rawValue, session: current.session)
            if existing.lane != link {
                try store.updateLane(id: id, lane: link, at: date)
            }
            if let status = currentStatus, existing.status != status {
                try store.updateStatus(id: id, status: status, at: date)
            }
        }
        return issues
    }

    private func importReports(_ reports: [LaneReport], lane: LaneRecord, threadId: String) throws {
        // Distinguish multiple reports stamped in the same instant in an append-only journal.
        var occurrences: [String: Int] = [:]
        for report in reports {
            let index = occurrences[report.at, default: 0]
            occurrences[report.at] = index + 1
            let id = "report:\(lane.key):\(report.at):\(index)"
            guard try !store.hasMessage(id: id) else { continue }
            let date = try Date.ISO8601FormatStyle(includingFractionalSeconds: report.at.contains(".")).parse(report.at)
            try store.appendMessage(DockMessage(
                id: id, threadId: threadId, role: .lane, text: report.text, source: .cli,
                createdAt: date, laneKey: lane.key
            ))
        }
    }
}
