import Foundation

/// Who wrote a message.
public enum MessageRole: String, Codable, Sendable, CaseIterable {
    case owner
    case requester
    case dori
    case lane
    case system
}

/// How a message entered the app.
public enum InputSource: String, Codable, Sendable, CaseIterable {
    case text
    case voice
    case cli
    case slack
}

/// One message in a thread.
public struct DockMessage: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var threadId: String
    public var role: MessageRole
    /// The text as sent or received.
    public var text: String
    /// What the owner originally typed or said before confirming, when it differs from `text`.
    public var rawInput: String?
    public var source: InputSource
    public var createdAt: Date
    /// The lane a lane report came from.
    public var laneKey: String?
    /// Evidence links attached to a lane report.
    public var evidence: [String]

    public init(
        id: String,
        threadId: String,
        role: MessageRole,
        text: String,
        rawInput: String? = nil,
        source: InputSource,
        createdAt: Date,
        laneKey: String? = nil,
        evidence: [String] = []
    ) {
        self.id = id
        self.threadId = threadId
        self.role = role
        self.text = text
        self.rawInput = rawInput
        self.source = source
        self.createdAt = createdAt
        self.laneKey = laneKey
        self.evidence = evidence
    }
}
