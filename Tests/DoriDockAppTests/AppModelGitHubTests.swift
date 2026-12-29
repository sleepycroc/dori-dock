import DoriDockCore
@testable import DoriDockApp
import Foundation
import Testing

@MainActor
struct AppModelGitHubTests {
    @Test func reloadingSettingsStartsAndStopsOnlyWithPeriodicSync() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let settings = SettingsStore(paths: paths, locations: .init())
        var profile = DoriProfile(id: "qa", name: "QA", workingDirectory: paths.root.path,
                                  configPath: paths.root.appendingPathComponent("config.json").path,
                                  stateDirOverride: paths.root.path, github: .init(login: "qa"))
        try settings.save(.init(profiles: [profile]))
        let idle = AppModel(paths: paths, runsPeriodicSync: false)
        #expect(idle.githubListeners.profiles.isEmpty)
        let live = AppModel(paths: paths)
        #expect(live.githubListeners.profiles == ["qa": profile])
        profile.github = nil
        try settings.save(.init(profiles: [profile]))
        live.reloadSettings()
        #expect(live.githubListeners.profiles.isEmpty)
        try settings.save(.init())
        live.reloadSettings()
    }
}
