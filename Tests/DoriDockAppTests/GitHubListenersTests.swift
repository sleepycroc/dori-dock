import DoriDockCore
@testable import DoriDockApp
import Foundation
import Testing

@MainActor
struct GitHubListenersTests {
    @Test func connectedProfilesReconcileIndependently() {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let listeners = GitHubListeners(paths: paths)
        var one = DoriProfile(id: "one", name: "One", workingDirectory: "~", github: .init(login: "first"))
        var two = DoriProfile(id: "two", name: "Two", workingDirectory: "~")
        // Cancel pending tasks on this actor before they start.
        listeners.reconcile([one, two])
        #expect(listeners.profiles == ["one": one])
        two.github = .init(login: "second")
        one.blocks = DockBlocks()
        listeners.reconcile([one, two])
        #expect(listeners.profiles == ["one": one, "two": two])
        one.github = nil
        listeners.reconcile([one, two])
        #expect(listeners.profiles == ["two": two])
        listeners.reconcile([])
        #expect(listeners.profiles.isEmpty)
    }
}
