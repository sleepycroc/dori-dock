import DoriDockCore

@MainActor
final class GitHubListeners {
    private let paths: DockPaths
    private var tasks: [String: Task<Void, Never>] = [:]
    private(set) var profiles: [String: DoriProfile] = [:]

    init(paths: DockPaths) {
        self.paths = paths
    }

    isolated deinit {
        for task in tasks.values { task.cancel() }
    }

    func reconcile(_ registered: [DoriProfile]) {
        var desired: [String: DoriProfile] = [:]
        for profile in registered where profile.github?.login.isEmpty == false {
            desired[profile.id] = profile
        }
        for (id, profile) in profiles where desired[id] != profile {
            tasks.removeValue(forKey: id)?.cancel()
        }
        for id in desired.keys where tasks[id] == nil {
            let source = GitHubSource(profileId: id, paths: paths)
            tasks[id] = Task { await source.listen() }
        }
        profiles = desired
    }
}
