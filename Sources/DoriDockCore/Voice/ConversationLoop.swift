import Foundation

public struct ConversationLoop: Sendable {
    public enum EndReason: Equatable, Sendable {
        case stopPhrase, idle, cancelled, error(String)
    }

    public enum State: Equatable, Sendable {
        case off
        case listening(threadId: String?)
        case confirming(text: String, threadId: String?, deadline: Date)
        case waiting(threadId: String)
        case speaking(threadId: String, messageId: String)
        case ended(EndReason)

        public var active: Bool {
            switch self {
            case .off, .ended: false
            case .listening, .confirming, .waiting, .speaking: true
            }
        }

        public var threadId: String? {
            switch self {
            case .off, .ended: nil
            case .listening(let id), .confirming(_, let id, _): id
            case .waiting(let id), .speaking(let id, _): id
            }
        }
    }

    public enum Event: Sendable {
        case start(threadId: String?)
        case captured(text: String, now: Date)
        case emptyTurn, cancelWindowElapsed
        case sent(threadId: String, at: Date = .now)
        case sendFailed(String)
        case replies([DockMessage])
        case speechFinished(messageId: String)
        case hotkey, cancel, failed(String)
    }

    public enum Effect: Equatable, Sendable {
        case startListening, stopListening
        case send(text: String, threadId: String?)
        case speak(DockMessage), stopSpeaking
        case openThread(String), end(EndReason)
    }

    public private(set) var state: State = .off
    private let speakReplies: Bool
    private var sending = false
    private var sentAt: Date?
    private var seen: Set<String> = []
    private var queue: [DockMessage] = []

    public init(speakReplies: Bool = true) {
        self.speakReplies = speakReplies
    }

    @discardableResult
    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .start(let id):
            guard !state.active else { return [] }
            self = Self(speakReplies: speakReplies)
            return listen(id)
        case .hotkey:
            switch state {
            case .off, .ended: return handle(.start(threadId: nil))
            case .listening: return [.stopListening]
            case .confirming, .waiting: return listen(state.threadId)
            case .speaking:
                queue.removeAll()
                sentAt = nil
                return [.stopSpeaking] + listen(state.threadId)
            }
        case .cancel:
            if case .confirming = state { return listen(state.threadId) }
            return end(.cancelled)
        case .failed(let message):
            return end(.error(message))
        case .emptyTurn:
            guard case .listening = state else { return [] }
            return end(.idle)
        case .captured(let text, let now):
            guard case .listening(let id) = state else { return [] }
            let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
            var command = draft.lowercased()
            while let last = command.last, last.isWhitespace || ".!?\u{3002}".contains(last) {
                command.removeLast()
            }
            switch command {
            case "stop", "end conversation", "goodbye", "\u{ADF8}\u{B9CC}", "\u{ADF8}\u{B9CC}\u{D574}",
                 "\u{C885}\u{B8CC}", "\u{B300}\u{D654} \u{C885}\u{B8CC}", "\u{B05D}":
                return end(.stopPhrase)
            case "details", "\u{C790}\u{C138}\u{D788}":
                guard let id else { return listen(nil) }
                return [.openThread(id)] + end(.stopPhrase)
            case "":
                return end(.idle)
            default:
                state = .confirming(text: draft, threadId: id, deadline: now.addingTimeInterval(1.5))
                return [.stopListening]
            }
        case .cancelWindowElapsed:
            guard case .confirming(let text, let id, _) = state, !sending else { return [] }
            sending = true
            return [.send(text: text, threadId: id)]
        case .sendFailed(let message):
            guard sending else { return [] }
            return end(.error(message))
        case .sent(let id, let date):
            guard sending else { return [] }
            sending = false
            sentAt = date
            state = .waiting(threadId: id)
            return queue.isEmpty ? [] : advance(id)
        case .replies(let messages):
            return receive(messages)
        case .speechFinished(let messageId):
            guard case .speaking(let id, let current) = state, current == messageId else { return [] }
            return advance(id)
        }
    }

    private mutating func receive(_ messages: [DockMessage]) -> [Effect] {
        // A hotkey follow-up can overlap an outstanding request. Buffer its
        // answer without interrupting capture or the undo window.
        guard let id = state.threadId, let sentAt else { return [] }
        for message in messages where message.threadId == id && message.role == .dori
            && message.createdAt > sentAt && seen.insert(message.id).inserted {
            queue.append(message)
        }
        guard !queue.isEmpty else { return [] }
        queue.sort { $0.createdAt < $1.createdAt }
        guard case .waiting = state else { return [] }
        return advance(id)
    }

    private mutating func advance(_ id: String) -> [Effect] {
        guard speakReplies, !queue.isEmpty else {
            queue.removeAll()
            sentAt = nil
            return listen(id)
        }
        let next = queue.removeFirst()
        state = .speaking(threadId: id, messageId: next.id)
        return [.speak(next)]
    }

    private mutating func listen(_ threadId: String?) -> [Effect] {
        sending = false
        state = .listening(threadId: threadId)
        return [.startListening]
    }

    private mutating func end(_ reason: EndReason) -> [Effect] {
        let cleanup: [Effect]
        switch state {
        case .off, .ended: return []
        case .listening: cleanup = [.stopListening]
        case .speaking: cleanup = [.stopSpeaking]
        case .waiting, .confirming: cleanup = []
        }
        sending = false
        state = .ended(reason)
        return cleanup + [.end(reason)]
    }
}
