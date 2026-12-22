import Foundation

extension ListeningSession.Failure {
    public var panelMessage: String {
        switch self {
        case .permissionDenied:
            "Microphone or speech recognition access is off. Allow both in System Settings > Privacy & Security."
        case .recognizerUnavailable:
            "Speech recognition is unavailable. Check your dictation language or try again later."
        case .recognitionFailed:
            "Speech recognition stopped unexpectedly. Press the hotkey to try again."
        case .serverFailed(let reason):
            "Transcription failed: \(reason)"
        case .audioInputUnavailable:
            "No microphone is available. Check your input device in System Settings > Sound."
        }
    }
}

/// The service owns the seen watermark. Previewing a reply never advances it.
public struct PanelState: Equatable, Sendable {
    public let name: String
    public let runningCount: Int
    public let showsFinish: Bool
    public struct OpenTarget: Equatable, Sendable {
        public let threadId: String
        public let profileId: String
    }

    /// Both the pill and the preview open the latest thread, even before its first reply.
    public let openTarget: OpenTarget?
    public let answer: String?

    public init(profile: DoriProfile?, pill: PillState?, latest: DockThread?, messages: [DockMessage]) {
        name = profile?.name ?? "No Dori"
        runningCount = pill?.runningCount ?? 0
        showsFinish = pill?.finishedSinceLastSeen ?? false
        if let profile, let latest {
            openTarget = OpenTarget(threadId: latest.id, profileId: profile.id)
        } else {
            openTarget = nil
        }
        let reply = messages.last { $0.threadId == latest?.id && $0.role == .dori }
        if let text = reply?.text {
            // Look at no more than 161 characters instead of counting a long reply.
            answer = text.dropFirst(160).isEmpty ? text : String(text.prefix(159)) + "…"
        } else {
            answer = nil
        }
    }
}

/// Freeze the destination when recording starts, even if a newer thread arrives.
public struct PanelCapture: Sendable {
    public enum HotkeyAction: Equatable, Sendable {
        case start, stop, cancelPendingStart, ignore
    }

    /// Retry failures, but leave a captured draft for explicit Send or Cancel.
    /// A second stop while speech is finalizing must not discard the last words.
    public static func hotkeyAction(for state: ListeningSession.State?, stopping: Bool) -> HotkeyAction {
        switch state {
        case nil, .failed, .sent, .cancelled: .start
        case .idle: .cancelPendingStart
        case .listening: stopping ? .ignore : .stop
        case .captured: .ignore
        }
    }

    public enum Action: Equatable, Sendable {
        case review
        case open(String)
        case noThread
        case send(String, threadId: String?)
    }

    public let profile: DoriProfile
    public let replyId: String?
    private let currentId: String?

    /// `replyTo` is the thread shown in the open chat, if any; without it speech starts a new thread.
    public init(profile: DoriProfile, panel: PanelState, replyTo: String?) {
        self.profile = profile
        replyId = replyTo
        currentId = replyTo ?? panel.openTarget?.threadId
    }

    public func action(for state: ListeningSession.State, confirmed: Bool) -> Action? {
        guard case .captured(let caption) = state else { return nil }
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.lowercased() == "details" || text == "자세히" {
            return currentId.map(Action.open) ?? .noThread
        }
        return confirmed ? .send(text, threadId: replyId) : .review
    }
}
