import Foundation

/// Each profile has its own new-thread draft as well as a draft for each reply.
public struct ConversationDrafts: Sendable {
    private struct Target: Hashable {
        let profileId: String
        let threadId: String?
    }

    private var entries: [Target: MessageDraft] = [:]

    public init() {}

    public subscript(profileId: String, threadId: String?) -> MessageDraft {
        get { entries[Target(profileId: profileId, threadId: threadId)] ?? MessageDraft() }
        set {
            let target = Target(profileId: profileId, threadId: threadId)
            entries[target] = newValue.isEmpty && !newValue.busy && newValue.mode == nil ? nil : newValue
        }
    }
}

public struct MessageDraft: Sendable {
    public struct Submission: Equatable, Sendable {
        public let text: String
        public let source: InputSource
        public let rawInput: String
        public let attachments: [PendingAttachment]
    }

    public var text = "" {
        didSet { resetReviewIfEmpty() }
    }
    public var attachments: [PendingAttachment] = [] {
        didSet { resetReviewIfEmpty() }
    }
    /// Both composers share the same lock while resolving a drop or delivering the draft.
    public var busy = false
    /// The send mode chosen for this message only; nil uses the profile's mode.
    public var mode: LeadSendMode?
    public private(set) var source: InputSource = .text
    public private(set) var rawInput: String?

    public init() {}

    fileprivate var isEmpty: Bool { text.isEmpty && attachments.isEmpty }

    private mutating func resetReviewIfEmpty() {
        guard isEmpty else { return }
        rawInput = nil
        source = .text
    }

    public var reviewing: Bool { rawInput != nil }
    public var canSubmit: Bool {
        !attachments.isEmpty || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public mutating func review() {
        guard canSubmit, !reviewing else { return }
        rawInput = text
    }

    public mutating func capture(_ transcript: String) {
        guard !reviewing, !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if !text.isEmpty { text += " " }
        text += transcript
        source = .voice
        review()
    }

    /// What to send once the draft is under review: the trimmed text, its source and the original input.
    /// The draft stays as it is until the caller clears it after a successful send.
    public var submission: Submission? {
        guard let rawInput, canSubmit else { return nil }
        return Submission(text: text.trimmingCharacters(in: .whitespacesAndNewlines), source: source,
                          rawInput: rawInput, attachments: attachments)
    }

    public mutating func cancel() {
        self = MessageDraft()
    }
}
