@testable import DoriDockApp
import DoriDockCore
import Foundation
import Testing

@MainActor
struct PhoneLaunchTests {
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var threads: [Bool] = []
        private var errors: [String] = []
        var ranOnMain: [Bool] { lock.withLock { threads } }
        var logged: [String] { lock.withLock { errors } }
        func ran() { lock.withLock { threads.append(Thread.isMainThread) } }
        func log(_ message: String) { lock.withLock { errors.append(message) } }
    }

    @Test(arguments: [Int32(0), 1])
    func launchInstallsOffTheMainThreadAndLogsFailures(status: Int32) async throws {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("phone-launch-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let bundle = home.appendingPathComponent("dori-dock.app", isDirectory: true)
        let daemon = bundle.appendingPathComponent("Contents/Resources/bin/dori-dock-phone")
        try FileManager.default.createDirectory(at: daemon.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: daemon)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: daemon.path)
        let recorder = Recorder()
        let agent = PhoneAgent(
            paths: DockPaths(root: home.appendingPathComponent(".dori-dock", isDirectory: true)), bundle: bundle,
            launchAgents: home.appendingPathComponent("LaunchAgents", isDirectory: true), uid: 4242, defaultHome: home,
            runner: { _ in
                recorder.ran()
                return .init(status: status, output: "denied")
            }
        )
        await AppDelegate.ensurePhone(agent, log: { recorder.log($0) }).value

        #expect(recorder.ranOnMain == (status == 0 ? [false, false] : [false]))
        let failure = PhoneAgentError.launchctl(command: "bootout", status: 1, output: "denied")
        #expect(recorder.logged == (status == 0 ? [] : [failure.description]))
    }
}
