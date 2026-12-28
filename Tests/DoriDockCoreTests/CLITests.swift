import DoriDockCore
import Foundation
import Testing

struct CLITests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let id = UUID().uuidString.lowercased()
    private var paths: DockPaths { DockPaths(environment: ["DORI_DOCK_HOME": home.path]) }
    private var config: URL { home.appendingPathComponent("config.json") }
    private let original = Data(#"{"private":"keep"}"#.utf8)

    private func fixture(executable: URL? = Bundle.main.executableURL) throws -> DockCLI {
        let profile = DoriProfile(id: id, name: "Work", workingDirectory: home.path, configPath: config.path)
        try SettingsStore(paths: paths, locations: .init()).add(profile)
        try original.write(to: config)
        return DockCLI(paths: paths, executable: executable)
    }

    private func cleanUp() {
        do { try FileManager.default.removeItem(at: home) }
        catch { Issue.record(error) }
    }

    @Test func receiveNotifiesObserverAndPersistsOneConversation() throws {
        defer { cleanUp() }
        let cli = try fixture()
        let store = try ThreadStore(profileId: id, paths: paths)
        let received = DispatchSemaphore(value: 0)
        let token = try StoreNotifier.observe(profileId: id, queue: DispatchQueue(label: id)) {
            received.signal()
        }
        defer { token.cancel() }
        let text = "--write\n$(date) 'quoted'"
        let reply = cli.run(["reply", "--dori", id, "--thread", "dock:t", "--text", text, "--key", "job"])
        try #require(reply.exitCode == 0)
        #expect(received.wait(timeout: .now() + 3) == .success)
        #expect(try store.thread(id: "t")?.status == .waiting)

        #expect(cli.run(["rename", "--thread", "t", "--title", "Release", "--dori", id]).exitCode == 0)
        #expect(cli.run(["done", "--dori", id, "--thread", "dock:t", "--key", "final", "--text", "Ready"]).exitCode == 0)
        let thread = try #require(try store.thread(id: "t"))
        #expect(thread.title == "Release")
        #expect(thread.status == .done)
        #expect(thread.lane?.laneKey == "final")
        let messages = try store.messages(threadId: "t")
        #expect(messages.map(\.role) == [.dori, .system, .dori])
        #expect(messages.map(\.text) == [text, "Dori named this thread \"Release\"", "Ready"])
        #expect(messages.map(\.laneKey) == ["job", nil, "final"])
    }

    @Test func replyCreatesThreadBeforeNamingIt() throws {
        defer { cleanUp() }
        let cli = try fixture()
        let result = cli.run(["reply", "--dori", id, "--thread", "dock:t", "--title", "Release", "--text", "Ready?"])
        try #require(result.exitCode == 0, "\(result.stderr)")
        let store = try ThreadStore(profileId: id, paths: paths)
        #expect(try store.thread(id: "t")?.title == "Release")
        let messages = try store.messages(threadId: "t")
        #expect(messages.map(\.role) == [.dori, .system])
        #expect(messages.map(\.text) == ["Ready?", "Dori named this thread \"Release\""])
    }

    @Test(arguments: ["", " \t\n"])
    func blankHookKeyPreservesExistingLane(key: String) throws {
        defer { cleanUp() }
        let cli = try fixture()
        let store = try ThreadStore(profileId: id, paths: paths)
        let lane = LaneLink(laneKey: "job", laneStatus: "closed", session: "s1")
        let now = Date()
        try store.createThread(DockThread(id: "t", createdAt: now, updatedAt: now, lane: lane))
        for command in ["reply", "done"] {
            let result = cli.run([command, "--dori", id, "--thread", "dock:t", "--text", command, "--key", key])
            #expect(result.exitCode == 0)
            #expect(try store.thread(id: "t")?.lane == lane)
        }
        #expect(try store.messages(threadId: "t").map(\.laneKey) == [nil, nil])
    }

    @Test func sendReturnsReusableThreadIDAndWritesOnlyOwnerMessagesToInbox() throws {
        defer { cleanUp() }
        let cli = try fixture()
        let sent = cli.run(["send", "--dori", id, "--text", "--key"])
        try #require(sent.exitCode == 0)
        let thread = sent.stdout
        let store = try ThreadStore(profileId: id, paths: paths)
        #expect(cli.run(["done", "--dori", id, "--thread", thread]).exitCode == 0)
        #expect(try store.thread(id: thread)?.status == .done)
        #expect(cli.run(["send", "--dori", id, "--thread", "dock:\(thread)", "--text", "more"]).exitCode == 0)
        #expect(try store.thread(id: thread)?.status == .working)
        let messages = try store.messages(threadId: thread)
        #expect(messages.map(\.source) == [.cli, .cli])
        #expect(messages.map(\.text) == ["--key", "more"])
        let inbox = try String(contentsOf: paths.inboundFile(id), encoding: .utf8)
        let lines = inbox.split(separator: "\n")
        try #require(lines.count == 2)
        #expect(lines.allSatisfy { $0.hasPrefix("INBOUND dock \(id) \(thread) ") })
        #expect(lines[0].hasSuffix(" owner \"--key\" title=missing"))
        #expect(lines[1].hasSuffix(" owner \"more\" title=missing"))
    }

    @Test func inboundOncePrintsOnlyNewLinesAndRemembersWhereItStopped() throws {
        defer { cleanUp() }
        let cli = try fixture()
        let inbound = ["inbound", "--dori", id, "--once"]
        let initial = cli.run(inbound)
        #expect(initial.exitCode == 0)
        #expect(initial.stdout.isEmpty)
        #expect(cli.run(["send", "--dori", id, "--text", "a"]).exitCode == 0)
        #expect(cli.run(["send", "--dori", id, "--text", "b"]).exitCode == 0)
        let lines = cli.run(inbound).stdout.split(separator: "\n")
        try #require(lines.count == 2)
        #expect(lines.allSatisfy { $0.hasPrefix("INBOUND ") })
        #expect(lines[0].hasSuffix(" owner \"a\" title=missing"))
        #expect(lines[1].hasSuffix(" owner \"b\" title=missing"))
        #expect(cli.run(inbound).stdout.isEmpty)
    }

    @Test func historyPrintsLatestMessagesOldestFirstWithoutChangingTheThread() throws {
        defer { cleanUp() }
        let cli = try fixture()
        let store = try ThreadStore(profileId: id, paths: paths)
        let start = Date(timeIntervalSince1970: 0)
        try store.createThread(DockThread(id: "t", createdAt: start, updatedAt: start))
        let history = ["history", "--dori", id, "--thread"]
        let empty = cli.run(history + ["t"])
        #expect(empty.exitCode == 0)
        #expect(empty.stdout.isEmpty)

        let messages: [(second: Double, role: MessageRole, text: String, lane: String?)] = [
            (3, .lane, "Built", "job"),
            (1, .owner, "say \"hi\"\nC:\\dir a/b", nil),
            (2, .dori, "Done", nil),
        ]
        for message in messages {
            try store.appendMessage(DockMessage(
                id: "m\(message.second)", threadId: "t", role: message.role, text: message.text, source: .cli,
                createdAt: Date(timeIntervalSince1970: message.second), laneKey: message.lane
            ))
        }
        try store.markSeen(id: "t", at: start)
        let thread = try store.thread(id: "t")
        let stored = try store.messages(threadId: "t")

        let lines = [
            #"1970-01-01T00:00:01Z owner "say \"hi\"\nC:\\dir a/b""#,
            #"1970-01-01T00:00:02Z dori "Done""#,
            #"1970-01-01T00:00:03Z lane "Built" lane=job"#,
        ]
        let all = cli.run(history + ["dock:t"])
        #expect(all.exitCode == 0)
        #expect(all.stdout == lines.joined(separator: "\n"))
        #expect(cli.run(history + ["t", "--limit", "2"]).stdout == lines.suffix(2).joined(separator: "\n"))
        #expect(try store.thread(id: "t") == thread)
        #expect(try store.messages(threadId: "t") == stored)

        let missing = cli.run(history + ["dock:absent"])
        #expect(missing.exitCode == 1)
        #expect(missing.stdout.isEmpty)
        #expect(missing.stderr == "dori-dock: Thread 'absent' does not exist")
    }

    @Test func hooksAndInstructionsResolveExecutableAndWriteBacksUpConfig() throws {
        defer { cleanUp() }
        let link = home.appendingPathComponent("alias")
        let cli = try fixture(executable: link)
        let binary = home.appendingPathComponent("Dock CLI")
        try Data().write(to: binary)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: binary)
        let path = binary.resolvingSymlinksInPath().path
        let args = ["hooks", "--dori", id]
        let preview = cli.run(args)
        try #require(preview.exitCode == 0)
        let json = try JSONDecoder().decode([String: [String: [String]]].self, from: Data(preview.stdout.utf8))
        let hooks = try #require(json["hooks"])
        let route = ["--dori", id, "--thread", "{thread}", "--text", "{text}", "--key", "{key}"]
        #expect(hooks["threadReply"] == [path, "reply"] + route)
        #expect(hooks["threadDone"] == [path, "done"] + route)
        #expect(try Data(contentsOf: config) == original)
        let instructions = cli.run(["instructions", "--dori", id])
        #expect(instructions.stdout.contains("'\(path)' rename --dori '\(id)'"))
        #expect(instructions.stdout.contains("'\(path)' inbound --dori '\(id)'"))

        let installed = cli.run(args + ["--write"])
        try #require(installed.exitCode == 0)
        let backup = URL(fileURLWithPath: installed.stdout)
        #expect(backup.pathExtension == "bak")
        #expect(try Data(contentsOf: backup) == original)
        let updated = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        #expect(updated["hooks"] as? [String: [String]] == hooks)
        #expect(updated["private"] as? String == "keep")
    }

    @Test func omoProfileSendsWithAutoReportsOmoFailuresAndDropsTheMonitor() throws {
        defer { cleanUp() }
        let profile = DoriProfile(
            id: id, name: "Work", workingDirectory: home.path, configPath: config.path,
            delivery: .omoThread(thread: "lead-1")
        )
        try SettingsStore(paths: paths, locations: .init()).add(profile)
        let omo = try FakeOmo()
        defer { omo.remove() }
        let cli = DockCLI(paths: paths, omo: omo.client)
        let rejected = cli.run(["send", "--dori", id, "--text", "hi", "--mode", "follow-up"])
        #expect(rejected.exitCode == 64)
        #expect(rejected.stdout.isEmpty)
        #expect(rejected.stderr == "dori-dock: Unexpected argument --mode")
        #expect(try omo.arguments() == nil)
        let sent = cli.run(["send", "--dori", id, "--text", "hi"])
        try #require(sent.exitCode == 0)
        let arguments = try #require(try omo.arguments())
        #expect(arguments[5] == "auto")
        #expect(arguments[8] == "lead-1")
        #expect(arguments[9].hasPrefix("INBOUND dock \(id) \(sent.stdout) "))
        #expect(cli.run(["send", "--dori", id, "--thread", sent.stdout, "--text", "more"]).exitCode == 0)
        #expect(try omo.arguments()?[5] == "auto")
        let lastCall = try omo.arguments()
        let history = cli.run(["history", "--dori", id, "--thread", sent.stdout])
        #expect(history.stdout.split(separator: "\n").count == 2)
        #expect(try omo.arguments() == lastCall)

        let rejecting = try FakeOmo(
            exitStatus: 1, stdout: #"{"kind":"error","error":{"code":"not_found","message":"No visible thread"}}"#
        )
        defer { rejecting.remove() }
        let failed = DockCLI(paths: paths, omo: rejecting.client).run(["send", "--dori", id, "--text", "again"])
        #expect(failed.exitCode == 1)
        #expect(failed.stdout.isEmpty)
        #expect(failed.stderr == "dori-dock: omo thread send failed: No visible thread")
        #expect(try ThreadStore(profileId: id, paths: paths).threads().count == 1)

        let instructions = cli.run(["instructions", "--dori", id])
        try #require(instructions.exitCode == 0)
        #expect(!instructions.stdout.contains("tail -n 0 -F"))
        #expect(cli.run(["inbound", "--dori", id, "--once"]).exitCode == 64)
        #expect(instructions.stdout.contains("omo thread lead-1"))
        for command in ["rename", "reply", "done"] {
            #expect(instructions.stdout.contains("' \(command) --dori '\(id)' --thread <threadId>"))
        }
    }

    @Test func unlinkedLaneSkipsThreadCommandsWithoutCreatingProfileData() throws {
        defer { cleanUp() }
        let cli = try fixture()
        for args in [["reply", "--text", "hello"], ["done"], ["rename", "--title", "title"], ["send", "--text", "hi"]] {
            let result = cli.run(args + ["--dori", id, "--thread", "none"])
            #expect(result.exitCode == 0)
            #expect(result.stdout.isEmpty)
            #expect(result.stderr.contains("no thread"))
        }
        #expect(!FileManager.default.fileExists(atPath: paths.profileDirectory(id).path))
    }

    @Test func invalidArgumentsReturnUsageErrors() throws {
        defer { cleanUp() }
        let cli = try fixture()
        for args in [
            ["unknown"], ["hooks", "--dori", "--write"], ["reply", "--dori", id, "--thread", "t"],
            ["send", "--dori", id, "--text"], ["hooks", "--dori", id, "--dori", id],
            ["instructions", "--write", "--dori", id], ["done", "--thread", "t"],
            ["done", "--dori", id, "--thread", "slack:t"], ["rename", "--dori", id, "--thread", "t", "--title", " "],
            ["reply", "--dori", id, "--thread", "t", "--text", "x", "--title", " "],
            ["send", "--dori", id, "--text", "go", "--mode", "now"], ["reply", "--dori", id, "--thread", "t", "--text", "x", "--mode", "steer"],
            ["send", "--dori", id, "--text", "go", "--mode", "steer"],
            ["history", "--dori", id], ["history", "--dori", id, "--thread", "slack:t"],
            ["history", "--dori", id, "--thread", "t", "--limit", "0"],
            ["history", "--dori", id, "--thread", "t", "--limit", "-1"],
            ["history", "--dori", id, "--thread", "t", "--limit", "abc"],
            ["inbound", "--dori", id, "--write"], ["reply", "--dori", id, "--thread", "t", "--text", "x", "--once"],
        ] {
            let result = cli.run(args)
            #expect(result.exitCode == 64, "\(args)")
            #expect(result.stdout.isEmpty)
            #expect(!result.stderr.isEmpty)
        }
    }

    @Test(arguments: ["reply", "done", "send"])
    func whitespaceTextIdentifiesTheEmptyOption(command: String) throws {
        defer { cleanUp() }
        let cli = try fixture()
        let result = cli.run([command, "--dori", id, "--thread", "t", "--text", " \t\n"])
        #expect(result.exitCode == 64)
        #expect(result.stderr == "dori-dock: --text must not be empty")
        #expect(!FileManager.default.fileExists(atPath: paths.profileDirectory(id).path))
    }

    @Test func corruptSettingsReportTheFileInsteadOfSwiftErrorDetails() throws {
        defer { cleanUp() }
        let cli = try fixture()
        try Data("{".utf8).write(to: paths.settingsFile)
        let result = cli.run(["hooks", "--dori", id])
        #expect(result.exitCode == 1)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr == "dori-dock: Cannot decode settings at \(paths.settingsFile.path)")
    }

    @Test func unknownProfileReportsOneLineWithoutCreatingData() {
        let cli = DockCLI(paths: paths)
        let result = cli.run(["done", "--dori", "absent\nprofile", "--thread", "t"])
        #expect(result.exitCode == 1)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.contains("absent"))
        #expect(result.stderr.firstIndex(where: { $0.isNewline }) == nil)
        #expect(!FileManager.default.fileExists(atPath: home.path))
    }
}
