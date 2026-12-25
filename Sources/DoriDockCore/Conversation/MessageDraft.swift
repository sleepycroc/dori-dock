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
    public static let marker = "\u{FFFC}"

    /// TextKit offsets are UTF-16. Resolve each surviving object, not a prefix of the previous list.
    public mutating func reconcile(_ value: String, editedRange: NSRange? = nil,
                                   attachmentAt: (Int) -> PendingAttachment?) {
        let string = value as NSString
        if let editedRange, !touchesToken(in: string, range: editedRange) {
            text = value
            return
        }
        var items: [PendingAttachment] = []
        var missing: [NSRange] = []
        var start = 0
        while start < string.length {
            let range = string.range(of: Self.marker, options: .literal,
                                     range: NSRange(location: start, length: string.length - start))
            guard range.location != NSNotFound else { break }
            if let item = attachmentAt(range.location) {
                items.append(item)
            } else {
                missing.append(range)
            }
            start = NSMaxRange(range)
        }
        if missing.isEmpty {
            text = value
        } else {
            let cleaned = NSMutableString(string: value)
            for range in missing.reversed() { cleaned.deleteCharacters(in: range) }
            text = cleaned as String
        }
        attachments = items
    }

    // The range is in the new storage. Its start and the unchanged suffix identify the old range.
    private func touchesToken(in updated: NSString, range: NSRange) -> Bool {
        guard NSMaxRange(range) <= updated.length else { return true }
        if updated.range(of: Self.marker, options: .literal, range: range).location != NSNotFound { return true }
        guard !attachments.isEmpty else { return false }
        let previous = text as NSString
        let removed = range.length + previous.length - updated.length
        guard removed >= 0 else { return true }
        let replaced = NSRange(location: range.location, length: removed)
        return previous.range(of: Self.marker, options: .literal, range: replaced).location != NSNotFound
    }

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

    /// Preserve spacing around inline tokens; trim plain drafts as before.
    /// The draft stays as it is until the caller clears it after a successful send.
    public var submission: Submission? {
        guard let rawInput, canSubmit else { return nil }
        let body = attachments.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
        return Submission(text: body, source: source,
                          rawInput: rawInput, attachments: attachments)
    }

    public mutating func cancel() {
        self = MessageDraft()
    }
}
