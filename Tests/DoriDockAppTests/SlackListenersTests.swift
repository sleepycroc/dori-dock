import DoriDockCore
@testable import DoriDockApp
import Foundation
import Testing

@MainActor
struct SlackListenersTests {
    @Test func enabledProfilesRequireBothTokensAndStopOnRemoval() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let listeners = SlackListeners(paths: paths)
        let profile = DoriProfile(id: "one", name: "One", workingDirectory: "~",
                                  slack: SlackSettings(appName: "App", ownerName: "Owner"))
        var other = profile
        other.id = "two"
        let credentials = SlackCredentialStore(paths: paths, profileId: profile.id)
        try credentials.save(kind: .bot, token: "xoxb-example")
        listeners.reconcile([profile, other])
        #expect(listeners.status.isEmpty)

        // Stay on this actor until all pending starts have been cancelled, before network I/O.
        try credentials.save(kind: .app, token: "xapp-example")
        listeners.reconcile([other, profile])
        #expect(listeners.status == ["one": .connecting])
        try credentials.remove(kind: .bot)
        listeners.reconcile([profile])
        #expect(listeners.status.isEmpty)
        try credentials.save(kind: .bot, token: "xoxb-replacement")
        listeners.reconcile([profile])
        #expect(listeners.status == ["one": .connecting])
        listeners.reconcile([])
        #expect(listeners.status.isEmpty)
    }
}
