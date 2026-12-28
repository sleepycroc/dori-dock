import DoriDockCore
import Foundation
import Observation

@MainActor
@Observable
final class SlackListeners {
    private struct Listener {
        let account: SlackAccount
        let task: Task<Void, Never>
    }

    private(set) var status: [String: SlackStatus] = [:]
    @ObservationIgnored private var listeners: [String: Listener] = [:]
    private let paths: DockPaths

    init(paths: DockPaths = DockPaths()) {
        self.paths = paths
    }

    isolated deinit {
        for listener in listeners.values { listener.task.cancel() }
    }

    func reconcile(_ profiles: [DoriProfile]) {
        var desired: [String: SlackAccount] = [:]
        var next: [String: SlackStatus] = [:]
        for profile in profiles where profile.slack?.enabled == true {
            do {
                let account = try SlackAccount(profile: profile, paths: paths)
                if account.canListen { desired[profile.id] = account }
            } catch {
                next[profile.id] = .error("Cannot read Slack credentials.")
            }
        }
        for (id, listener) in listeners where listener.account != desired[id] {
            listener.task.cancel()
            listeners[id] = nil
        }
        for (id, account) in desired {
            if listeners[id] != nil {
                next[id] = status[id]
                continue
            }
            next[id] = .connecting
            let task = Task { [weak self] in
                await SlackBridge(account: account).listen { [weak self] state in
                    await self?.receive(state, id: id)
                }
            }
            listeners[id] = Listener(account: account, task: task)
        }
        if status != next { status = next }
    }

    private func receive(_ state: SlackStatus, id: String) {
        guard !Task.isCancelled else { return }
        status[id] = state
    }
}
