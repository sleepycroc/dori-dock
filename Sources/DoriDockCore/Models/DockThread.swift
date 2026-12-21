import Foundation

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

    public init(
        id: String,
        title: String? = nil,
        status: ThreadStatus = .working,
        createdAt: Date,
        updatedAt: Date,
        lane: LaneLink? = nil,
        lastSeenAt: Date? = nil,
        finishedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lane = lane
        self.lastSeenAt = lastSeenAt
        self.finishedAt = finishedAt
    }

    /// The messenger thread reference Dori stores on its lanes.
    public var messengerThread: String { "dock:\(id)" }
}
