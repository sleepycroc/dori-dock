import Darwin
import DoriDockCore
import Foundation
import Testing

/// Stands in for launchctl: records every call and never touches the real one.
private final class FakeLaunchctl: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [[String]] = []
    private let answer: @Sendable ([String]) throws -> PhoneAgent.CommandResult

    init(answer: @escaping @Sendable ([String]) throws -> PhoneAgent.CommandResult = { _ in .init(status: 0, output: "") }) {
        self.answer = answer
    }

    var calls: [[String]] { lock.withLock { recorded } }

    func run(_ arguments: [String]) throws -> PhoneAgent.CommandResult {
        lock.withLock { recorded.append(arguments) }
        return try answer(arguments)
    }
}

private struct PhoneFixture {
    static let label = "io.github.sleepycroc.dori-dock.phone"
    static let service = "gui/4242/\(label)"

    let home: URL
    let bundle: URL
    let launchAgents: URL
    let paths: DockPaths
    var phone: PhonePaths { PhonePaths(paths: paths) }
    var plist: URL { launchAgents.appendingPathComponent("\(Self.label).plist") }
    var daemon: URL { bundle.appendingPathComponent("Contents/Resources/bin/dori-dock-phone") }
    var installCalls: [[String]] { [["bootout", Self.service], ["bootstrap", "gui/4242", plist.path]] }

    init(root: String = ".dori-dock", bundled: Bool = true) throws {
        home = try adapterHome()
        bundle = home.appendingPathComponent("Applications/dori-dock.app", isDirectory: true)
        launchAgents = home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        paths = DockPaths(root: home.appendingPathComponent(root, isDirectory: true))
        if bundled {
            try FileManager.default.createDirectory(at: daemon.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: daemon)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: daemon.path)
        }
    }

    func agent(_ launchctl: FakeLaunchctl, bundle: URL? = nil) -> PhoneAgent {
        PhoneAgent(
            paths: paths, bundle: bundle ?? self.bundle, launchAgents: launchAgents, uid: 4242, defaultHome: home,
            runner: { try launchctl.run($0) }
        )
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func remove() {
        do { try FileManager.default.removeItem(at: home) }
        catch { Issue.record(error) }
    }
}

struct PhonePathsTests {
    @Test func phoneFilesLiveUnderTheDockRoot() {
        let phone = PhonePaths(paths: DockPaths(root: URL(fileURLWithPath: "/Users/someone/.dori-dock", isDirectory: true)))
        #expect(phone.home.path == "/Users/someone/.dori-dock/_phone")
        #expect(phone.socket.path == "/Users/someone/.dori-dock/_phone/admin.sock")
        #expect(phone.outputLog.path == "/Users/someone/.dori-dock/_phone/logs/phone.out.log")
        #expect(phone.errorLog.path == "/Users/someone/.dori-dock/_phone/logs/phone.err.log")
        #expect(phone.disabled.path == "/Users/someone/.dori-dock/_phone/disabled")
    }
}

struct PhoneAgentTests {
    @Test func installWritesTheExactJobAndReloadsIt() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let plist = fixture.plist
        let launchctl = FakeLaunchctl { arguments in
            if arguments.first == "bootstrap" {
                #expect(FileManager.default.fileExists(atPath: plist.path))
            }
            return .init(status: 0, output: "")
        }
        try fixture.agent(launchctl).install()

        #expect(launchctl.calls == fixture.installCalls)
        let job = try #require(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? NSDictionary)
        let bin = fixture.bundle.appendingPathComponent("Contents/Resources/bin").path
        let expected: NSDictionary = [
            "Label": PhoneFixture.label,
            "ProgramArguments": [
                "\(bin)/dori-dock-phone", "--home", fixture.phone.home.path, "--dock-bin", "\(bin)/dori-dock",
            ],
            "RunAtLoad": true,
            "KeepAlive": ["PathState": ["\(bin)/dori-dock-phone": true]],
            "AssociatedBundleIdentifiers": ["io.github.sleepycroc.dori-dock"],
            "StandardOutPath": fixture.phone.outputLog.path,
            "StandardErrorPath": fixture.phone.errorLog.path,
            "EnvironmentVariables": ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"],
        ]
        #expect(job == expected)
        #expect(fixture.exists(fixture.phone.outputLog.deletingLastPathComponent()))
        let attributes = try FileManager.default.attributesOfItem(atPath: fixture.phone.home.path)
        #expect(attributes[.posixPermissions] as? Int == 0o700)
    }

    /// 3 is "No such process" and 113 is "Could not find service".
    @Test(arguments: [Int32(3), 113])
    func aJobThatIsNotLoadedCanBeInstalledAndUninstalled(status: Int32) throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let launchctl = FakeLaunchctl { .init(status: $0.first == "bootout" ? status : 0, output: "") }
        let agent = fixture.agent(launchctl)
        try agent.install()
        #expect(launchctl.calls == fixture.installCalls)
        try agent.uninstall(purge: false)
        #expect(!fixture.exists(fixture.plist))
    }

    @Test func anyOtherBootoutFailureStopsInstallAndUninstall() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        try fixture.agent(FakeLaunchctl()).install()
        let database = fixture.phone.home.appendingPathComponent("registry.db")
        try Data("devices".utf8).write(to: database)

        let launchctl = FakeLaunchctl { _ in .init(status: 1, output: "Operation not permitted") }
        let agent = fixture.agent(launchctl)
        let failure = PhoneAgentError.launchctl(command: "bootout", status: 1, output: "Operation not permitted")
        #expect(throws: failure) { try agent.install() }
        #expect(throws: failure) { try agent.uninstall(purge: true) }
        #expect(launchctl.calls == [["bootout", PhoneFixture.service], ["bootout", PhoneFixture.service]])
        #expect(fixture.exists(database))
    }

    @Test func aFailedBootstrapIsRetriedOnTheNextLaunch() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let failing = FakeLaunchctl { .init(status: $0.first == "bootstrap" ? 5 : 0, output: "Input/output error") }
        #expect(throws: PhoneAgentError.launchctl(command: "bootstrap", status: 5, output: "Input/output error")) {
            try fixture.agent(failing).install()
        }
        let working = FakeLaunchctl()
        #expect(try fixture.agent(working).installIfNeeded())
        #expect(working.calls == fixture.installCalls)
    }

    @Test func aScratchRootIsRefusedBeforeAnythingChanges() throws {
        let fixture = try PhoneFixture(root: "scratch")
        defer { fixture.remove() }
        let launchctl = FakeLaunchctl()
        let agent = fixture.agent(launchctl)
        let refusal = PhoneAgentError.scratchRoot(fixture.paths.root.path)
        #expect(throws: refusal) { try agent.install() }
        #expect(throws: refusal) { try agent.uninstall(purge: true) }
        #expect(try !agent.installIfNeeded())
        #expect(launchctl.calls.isEmpty)
        #expect(!fixture.exists(fixture.paths.root))
        #expect(!fixture.exists(fixture.launchAgents))
    }

    @Test func aBundleWithoutTheDaemonIsRefusedBeforeAnythingChanges() throws {
        let fixture = try PhoneFixture(bundled: false)
        defer { fixture.remove() }
        let launchctl = FakeLaunchctl()
        let agent = fixture.agent(launchctl)
        #expect(throws: PhoneAgentError.daemonMissing(fixture.daemon.path)) { try agent.install() }
        #expect(try !agent.installIfNeeded())
        #expect(launchctl.calls.isEmpty)
        #expect(!fixture.exists(fixture.paths.root))
        #expect(!fixture.exists(fixture.launchAgents))
    }

    @Test func uninstallKeepsDataAndStaysOffUntilAnExplicitInstall() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let launchctl = FakeLaunchctl()
        let agent = fixture.agent(launchctl)
        try agent.install()
        let database = fixture.phone.home.appendingPathComponent("registry.db")
        try Data("devices".utf8).write(to: database)

        try agent.uninstall(purge: false)
        #expect(launchctl.calls.last == ["bootout", PhoneFixture.service])
        #expect(!fixture.exists(fixture.plist))
        #expect(fixture.exists(database))
        #expect(fixture.exists(fixture.phone.disabled))
        let calls = launchctl.calls
        #expect(try !agent.installIfNeeded())
        #expect(launchctl.calls == calls)

        try agent.install()
        #expect(!fixture.exists(fixture.phone.disabled))
        #expect(fixture.exists(fixture.plist))
    }

    @Test func purgeRemovesEverythingButTheDisabledMarker() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let agent = fixture.agent(FakeLaunchctl())
        try agent.install()
        try Data("devices".utf8).write(to: fixture.phone.home.appendingPathComponent("registry.db"))
        let settings = fixture.paths.settingsFile
        try Data("{}".utf8).write(to: settings)

        try agent.uninstall(purge: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.phone.home.path) == ["disabled"])
        #expect(fixture.exists(settings))
        #expect(try !agent.installIfNeeded())
    }

    @Test func launchInstallsOnlyAMissingOrDifferentJob() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let launchctl = FakeLaunchctl { _ in .init(status: 0, output: "\tprogram = \(fixture.daemon.path)\n") }
        let agent = fixture.agent(launchctl)
        #expect(try agent.installIfNeeded())
        #expect(launchctl.calls == fixture.installCalls)
        #expect(try !agent.installIfNeeded())
        let checked = fixture.installCalls + [["print", PhoneFixture.service]]
        #expect(launchctl.calls == checked)

        try Data("not a plist".utf8).write(to: fixture.plist)
        #expect(try agent.installIfNeeded())
        #expect(launchctl.calls == checked + fixture.installCalls)

        let moved = fixture.home.appendingPathComponent("Moved/dori-dock.app", isDirectory: true)
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: fixture.bundle, to: moved)
        #expect(try fixture.agent(launchctl, bundle: moved).installIfNeeded())
        #expect(launchctl.calls == checked + fixture.installCalls + fixture.installCalls)
    }

    @Test func statusComesFromTheJobItselfNotItsEndpoints() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        func status(_ code: Int32, _ output: String) throws -> PhoneAgent.Status {
            let launchctl = FakeLaunchctl { _ in .init(status: code, output: output) }
            let status = try fixture.agent(launchctl).status()
            #expect(launchctl.calls == [["print", PhoneFixture.service]])
            return status
        }
        let running = "\(PhoneFixture.service) = {\n\tactive count = 1\n\tstate = running\n\n\tpid = 731\n}\n"
        let waiting = "\(PhoneFixture.service) = {\n\tendpoints = {\n\t\tstate = running\n\t\tpid = 9\n\t}\n\tstate = not running\n}\n"
        #expect(try status(0, running) == .running(pid: 731))
        #expect(try status(0, waiting) == .stopped)
        #expect(try status(113, "Could not find service") == .notLoaded)
        #expect(throws: PhoneAgentError.launchctl(command: "print", status: 1, output: "denied")) {
            try status(1, "denied")
        }
    }
}

struct PhoneAgentRecoveryTests {
    @Test func automaticInstallAndUninstallHoldExclusiveHomeLockAndRespectOptOut() throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        let runner = FakeLaunchctl { args in
            let fd = open(fixture.phone.home.path, O_RDONLY | O_DIRECTORY)
            try #require(fd >= 0)
            defer { close(fd) }
            let result = flock(fd, LOCK_EX | LOCK_NB)
            let code = errno
            #expect(result == -1 && code == EWOULDBLOCK)
            if args.first == "bootstrap" {
                try Data().write(to: fixture.phone.disabled)
            }
            return .init(status: 0, output: "")
        }
        let agent = fixture.agent(runner)
        #expect(try agent.installIfNeeded())
        #expect(fixture.exists(fixture.phone.disabled))
        try agent.uninstall(purge: false)
        #expect(try !agent.installIfNeeded())
        try fixture.agent(FakeLaunchctl()).install()
        #expect(!fixture.exists(fixture.phone.disabled))
    }

    @Test(arguments: ["bootout", "bootstrap"])
    func failedRepointRestoresPreviousJobAndRetries(command: String) throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        try fixture.agent(FakeLaunchctl()).install()
        let original = try Data(contentsOf: fixture.plist)
        let moved = fixture.home.appendingPathComponent("new.app")
        try FileManager.default.moveItem(at: fixture.bundle, to: moved)
        let failing = FakeLaunchctl { .init(status: $0.first == command ? 1 : 0, output: "denied") }
        #expect(throws: PhoneAgentError.self) { try fixture.agent(failing, bundle: moved).installIfNeeded() }
        #expect(try Data(contentsOf: fixture.plist) == original)
        let healthy = FakeLaunchctl()
        #expect(try fixture.agent(healthy, bundle: moved).installIfNeeded())
        #expect(healthy.calls == fixture.installCalls)
    }

    @Test(arguments: [Int32(0), 113])
    func matchingPlistCannotHideWrongOrUnloadedJob(status: Int32) throws {
        let fixture = try PhoneFixture()
        defer { fixture.remove() }
        try fixture.agent(FakeLaunchctl()).install()
        let runner = FakeLaunchctl { args in
            .init(status: args.first == "print" ? status : 0, output: "\tprogram = /old/receiver\n")
        }
        #expect(try fixture.agent(runner).installIfNeeded())
        #expect(runner.calls == [["print", PhoneFixture.service]] + fixture.installCalls)
    }
}
