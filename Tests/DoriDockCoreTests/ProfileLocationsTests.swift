import DoriDockCore
import Foundation
import Testing

struct ProfileLocationsTests {
    private func makeHome() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dock-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func profile(config: String = DoriProfile.defaultConfigPath, override: String? = nil) -> DoriProfile {
        DoriProfile(id: "work", name: "Work", workingDirectory: "/tmp/work", configPath: config, stateDirOverride: override)
    }

    @Test func missingConfigUsesDefaultStateDir() throws {
        let home = try makeHome()
        let locations = ProfileLocations(homeDirectory: home.path)
        #expect(try locations.effectiveStateDirectory(for: profile()) == home.appendingPathComponent(".dori/state").path)
        #expect(locations.configPath(for: profile()) == home.appendingPathComponent(".dori/config.json").path)
    }

    @Test func configStateDirIsExpanded() throws {
        let home = try makeHome()
        let config = home.appendingPathComponent("work.json")
        try Data(#"{"stateDir": "~/dori-work/state"}"#.utf8).write(to: config)
        let locations = ProfileLocations(homeDirectory: home.path)
        #expect(try locations.effectiveStateDirectory(for: profile(config: config.path)) == home.appendingPathComponent("dori-work/state").path)
    }

    @Test func overrideWinsOverConfig() throws {
        let home = try makeHome()
        let config = home.appendingPathComponent("work.json")
        try Data(#"{"stateDir": "/elsewhere"}"#.utf8).write(to: config)
        let locations = ProfileLocations(homeDirectory: home.path)
        #expect(try locations.effectiveStateDirectory(for: profile(config: config.path, override: "~/override")) == home.appendingPathComponent("override").path)
    }

    @Test func malformedConfigIsAnError() throws {
        let home = try makeHome()
        let config = home.appendingPathComponent("bad.json")
        try Data("{not json".utf8).write(to: config)
        let locations = ProfileLocations(homeDirectory: home.path)
        #expect(throws: ProfileLocationError.self) {
            try locations.effectiveStateDirectory(for: profile(config: config.path))
        }
        try Data(#"{"stateDir": 3}"#.utf8).write(to: config)
        #expect(throws: ProfileLocationError.self) {
            try locations.effectiveStateDirectory(for: profile(config: config.path))
        }
    }

    @Test func dockPathsHonorsEnvironment() {
        let custom = DockPaths(environment: ["DORI_DOCK_HOME": "~/custom-dock"], homeDirectory: "/Users/someone")
        #expect(custom.root.path == "/Users/someone/custom-dock")
        let standard = DockPaths(environment: [:], homeDirectory: "/Users/someone")
        #expect(standard.storeFile("work").path == "/Users/someone/.dori-dock/work/store.sqlite")
        #expect(standard.inboundFile("work").path == "/Users/someone/.dori-dock/work/inbound.log")
    }
}
