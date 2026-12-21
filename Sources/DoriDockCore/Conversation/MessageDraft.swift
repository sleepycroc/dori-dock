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
            entries[target] = newValue.text.isEmpty && !newValue.reviewing ? nil : newValue
        }
    }
}

public struct MessageDraft: Sendable {
    public var text = ""
    public private(set) var source: InputSource = .text
    public private(set) var rawInput: String?

    public init() {}

    public var reviewing: Bool { rawInput != nil }
    public var canSubmit: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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

    public mutating func confirm(send: (String, InputSource, String) -> Bool) {
        guard let rawInput, canSubmit else { return }
        if send(text.trimmingCharacters(in: .whitespacesAndNewlines), source, rawInput) {
            cancel()
        }
    }

    public mutating func cancel() {
        self = MessageDraft()
    }
}
