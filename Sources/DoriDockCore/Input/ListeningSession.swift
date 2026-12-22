import Foundation

public struct ListeningSession: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case permissionDenied
        case recognizerUnavailable
        case recognitionFailed
        case serverFailed(String)
        case audioInputUnavailable
    }

    public enum State: Equatable, Sendable {
        case idle
        case listening(String)
        case captured(String)
        case sent(String)
        case cancelled
        case failed(Failure)
    }

    public enum Event: Sendable {
        case start
        case partial(String)
        case stop
        case finish
        case edit(String)
        case confirm
        case cancel
        case fail(Failure)
    }

    public private(set) var state: State = .idle
    private var inputEnded = false

    public init() {}

    public mutating func handle(_ event: Event) {
        switch event {
        case .start:
            switch state {
            case .idle, .cancelled, .failed, .sent:
                inputEnded = false
                state = .listening("")
            case .listening, .captured:
                break
            }
        case .partial(let text):
            guard case .listening = state else { return }
            state = .listening(text)
        case .stop:
            guard case .listening = state else { return }
            inputEnded = true
        case .fail(.recognitionFailed), .finish:
            guard case .listening(let text) = state else { return }
            let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if case .fail(let reason) = event, !inputEnded, draft.isEmpty {
                state = .failed(reason)
                return
            }
            state = draft.isEmpty ? .idle : .captured(draft)
        case .edit(let text):
            guard case .captured = state else { return }
            state = .captured(text)
        case .confirm:
            guard case .captured(let text) = state else { return }
            let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !message.isEmpty else { return }
            state = .sent(message)
        case .cancel:
            switch state {
            case .listening, .captured:
                state = .cancelled
            case .idle, .sent, .cancelled, .failed:
                break
            }
        case .fail(let reason):
            guard case .listening = state else { return }
            state = .failed(reason)
        }
    }
}
