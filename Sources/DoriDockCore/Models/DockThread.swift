import Foundation

public enum ThreadPlacement: String, Codable, Sendable, CaseIterable { case main, slackDori }
public enum DockSource: String, Codable, Sendable, CaseIterable { case dock, slack, github }

/// What a thread is doing, as the owner sees it.
public enum ThreadStatus: String, Codable, Sendable, CaseIterable {
    /// Dori or a lane is working on it.
    case working
    /// It waits on the owner (a question, a blocker, or Dori's reply awaiting a follow-up).
    case waiting
    /// The job finished.
    case done
}

/// The Dori lane (job) a thread is linked to, as last read from the lane registry.
public struct LaneLink: Codable, Hashable, Sendable {
    public var laneKey: String
    /// The registry's raw lane status (`working`, `paused`, `done-claimed`, `verified-done`, `not-done`, `closed`).
    public var laneStatus: String?
    /// The agent session id recorded for the lane, used to reopen it.
    public var session: String?

    public init(laneKey: String, laneStatus: String? = nil, session: String? = nil) {
        self.laneKey = laneKey
        self.laneStatus = laneStatus
        self.session = session
    }
}

/// One conversation with a Dori. Its id is the `<threadId>` in `dock:<threadId>`.
public struct DockThread: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The short name Dori gave the thread; nil until Dori names it.
    public var title: String?
    public var status: ThreadStatus
    public var createdAt: Date
    public var updatedAt: Date
    public var lane: LaneLink?
    /// When the owner last looked at this thread; a finish after it shows the finished mark.
    public var lastSeenAt: Date?
    /// When the current done state began, if known.
    public var finishedAt: Date?
    public var placement: ThreadPlacement
    public var source: DockSource
    public var customStatus: String?
    public var labels: [String]

    public init(
        id: String,
        title: String? = nil,
        status: ThreadStatus = .working,
        createdAt: Date,
        updatedAt: Date,
        lane: LaneLink? = nil,
        lastSeenAt: Date? = nil,
        finishedAt: Date? = nil,
        placement: ThreadPlacement = .main,
        source: DockSource = .dock,
        customStatus: String? = nil,
        labels: [String] = []
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lane = lane
        self.lastSeenAt = lastSeenAt
        self.finishedAt = finishedAt
        self.placement = placement
        self.source = source
        self.customStatus = customStatus
        self.labels = labels
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: c.decode(String.self, forKey: .id), title: c.decodeIfPresent(String.self, forKey: .title),
                      status: c.decode(ThreadStatus.self, forKey: .status), createdAt: c.decode(Date.self, forKey: .createdAt),
                      updatedAt: c.decode(Date.self, forKey: .updatedAt), lane: c.decodeIfPresent(LaneLink.self, forKey: .lane),
                      lastSeenAt: c.decodeIfPresent(Date.self, forKey: .lastSeenAt),
                      finishedAt: c.decodeIfPresent(Date.self, forKey: .finishedAt),
                      placement: c.decodeIfPresent(ThreadPlacement.self, forKey: .placement) ?? .main,
                      source: c.decodeIfPresent(DockSource.self, forKey: .source) ?? .dock,
                      customStatus: c.decodeIfPresent(String.self, forKey: .customStatus),
                      labels: c.decodeIfPresent([String].self, forKey: .labels) ?? [])
    }

    /// The messenger thread reference Dori stores on its lanes.
    public var messengerThread: String { "dock:\(id)" }
}
