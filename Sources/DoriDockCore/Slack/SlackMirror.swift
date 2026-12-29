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
            } catch SlackError.api(let code) where !["ratelimited", "internal_error", "service_unavailable",
                                                     "request_timeout", "fatal_error"].contains(code) {
                try store.appendMessage(.init(id: UUID().uuidString, threadId: item.thread, role: .system,
                                              text: "Slack reply failed: \(code)", source: .slack, createdAt: Date()))
                continue
            } catch {
                try store.retryMirror(item)
                try Task.checkCancellation()
                await status(.error("Slack reply pending: \(SlackError.report(error))"))
                return
            }
            try store.finishMirror(item, ts: ts)
        }
    }
}
