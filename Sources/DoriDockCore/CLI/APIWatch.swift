import Foundation

extension ThreadService {
    func watch(profileId: String, interval: TimeInterval, emit: (String) -> Void) throws {
        let wake = DispatchSemaphore(value: 0)
        let queue = DispatchQueue(label: "\(DoriDock.bundleIdentifier).watch.\(profileId)")
        let token = try StoreNotifier.observe(profileId: profileId, queue: queue) { wake.signal() }
        defer { token.cancel() }

        try sync()
        var previous = Dictionary(uniqueKeysWithValues: try store.threads().map { ($0.id, $0) })
        emit(try APIOutput.line(["event": "ready"]))
        while !Task.isCancelled {
            _ = wake.wait(timeout: .now() + interval)
            try sync()
            for thread in try store.threads() {
                let old = previous.updateValue(thread, forKey: thread.id)
                guard old?.status != thread.status || old?.updatedAt != thread.updatedAt
                    || old?.title != thread.title || old?.finishedAt != thread.finishedAt
                    || old?.lastSeenAt != thread.lastSeenAt else { continue }
                let fields = APIOutput.thread(thread)
                emit(try APIOutput.line(["event": "thread.changed", "thread": fields]))
                if thread.status == .done, let finish = thread.finishedAt, finish != old?.finishedAt {
                    emit(try APIOutput.line(["event": "thread.done", "thread": fields]))
                }
            }
        }
    }
}
