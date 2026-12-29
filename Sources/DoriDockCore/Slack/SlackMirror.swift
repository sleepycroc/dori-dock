import Foundation

extension SlackService {
    func mirrorReplies() async throws {
        let store = threads.store
        for item in try store.mirrors(team: identity.team) {
            try Task.checkCancellation()
            _ = try account.currentSettings(identity)
            guard try store.reserveMirror(item) else { continue }
            let ts: String
            do {
                ts = try await api.post(SlackContent.redacted(item.text), channel: item.channel,
                                        threadTs: item.root, token: token)
            } catch SlackError.api(let code) where ["ratelimited", "rate_limited", "service_unavailable"].contains(code) {
                try store.retryMirror(item)
                await status(.error("Slack reply pending: \(code)"))
                return
            } catch SlackError.api(let code) where !["internal_error", "request_timeout", "fatal_error"].contains(code) {
                try store.appendMessage(.init(id: UUID().uuidString, threadId: item.thread, role: .system,
                                              text: "Slack reply failed: \(code)", source: .slack, createdAt: Date()))
                continue
            } catch {
                // Leave the reservation in place across notifications and reconnects.
                try store.appendMessage(.init(id: UUID().uuidString, threadId: item.thread, role: .system,
                                              text: "Slack delivery uncertain. Check the Slack thread before resending.",
                                              source: .slack, createdAt: Date()))
                continue
            }
            try store.finishMirror(item, ts: ts)
        }
    }
}
