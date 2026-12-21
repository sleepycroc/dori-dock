import Foundation

/// The service owns the seen watermark. Previewing a reply never advances it.
public struct PanelState: Equatable, Sendable {
    public let name: String
    public let runningCount: Int
    public let showsFinish: Bool
    public let threadId: String?
    public let answer: String?

    public init(profile: DoriProfile?, pill: PillState?, latest: DockThread?, messages: [DockMessage]) {
        name = profile?.name ?? "No Dori"
        runningCount = pill?.runningCount ?? 0
        showsFinish = pill?.finishedSinceLastSeen ?? false
        threadId = latest?.id
        let reply = messages.last { $0.threadId == latest?.id && $0.role == .dori }
        if let text = reply?.text {
            answer = text.count > 160 ? String(text.prefix(159)) + "…" : text
        } else {
            answer = nil
        }
    }
}

/// Freeze the destination when recording starts, even if a newer thread arrives.
public struct PanelCapture: Sendable {
    public enum Action: Equatable, Sendable {
        case review
        case open(String)
        case noThread
        case send(String, threadId: String?)
    }

    public let profile: DoriProfile
    public let replyId: String?
    private let currentId: String?

    public init(profile: DoriProfile, panel: PanelState, expanded: Bool) {
        self.profile = profile
        currentId = panel.threadId
        replyId = expanded && panel.answer != nil ? panel.threadId : nil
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
