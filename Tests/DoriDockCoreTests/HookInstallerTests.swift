import DoriDockCore
import Foundation
import Testing

struct HookInstallerTests {
    private let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~", configPath: "~/work.json")
    private let cli = "/Applications/Dori Dock/bin/dori-dock"

    @Test func previewIsReadOnlyAndInstallPreservesUnrelatedSettingsAndBacksUpOnce() throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent("work.json")
        let original = Data(#"{"custom":{"enabled":true},"hooks":{"other":["keep"],"threadReply":["old"]}}"#.utf8)
        try original.write(to: file)
        let installer = HookInstaller(profile: profile, cliPath: cli, locations: ProfileLocations(homeDirectory: home.path))
        let preview = try installer.preview()
        #expect(try Data(contentsOf: file) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.path) == ["work.json"])

        let backup = try #require(try installer.install())
        #expect(try Data(contentsOf: backup) == original)
        let installed = try Data(contentsOf: file)
        #expect(installed == preview)
        let object = try #require(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        #expect(object["custom"] as? [String: Bool] == ["enabled": true])
        let hooks = try #require(object["hooks"] as? [String: [String]])
        #expect(hooks["other"] == ["keep"])
        for command in ["reply", "done"] {
            let key = command == "reply" ? "threadReply" : "threadDone"
            #expect(hooks[key] == [
                cli, command, "--dori", "work", "--thread", "{thread}", "--text", "{text}", "--key", "{key}",
            ])
        }
        #expect(try installer.install() == nil)
        #expect(try Data(contentsOf: file) == installed)
        let names = try FileManager.default.contentsOfDirectory(atPath: home.path)
        #expect(Set(names) == ["work.json", backup.lastPathComponent])
    }

    @Test(arguments: ["{", "[]", #"{"hooks":"invalid"}"#])
    func invalidConfigIsNeverOverwritten(json: String) throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent("work.json")
        try Data(json.utf8).write(to: file)
        let installer = HookInstaller(profile: profile, cliPath: cli, locations: ProfileLocations(homeDirectory: home.path))
        #expect(throws: (any Error).self) { try installer.install() }
        #expect(try Data(contentsOf: file) == Data(json.utf8))
    }

    @Test func instructionsDescribeSkillTagsAndThreadRouting() {
        let lines = LeadInstructions.generate(profile: profile, cliPath: cli).components(separatedBy: "\n")
        #expect(lines.contains(
            "Read each line as INBOUND dock <id> <threadId> <ISO8601 timestamp> owner <JSON string>[ reopen=<laneKey>][ skill=<wis|wym>][ title=missing]."
        ))
        #expect(lines.contains { $0.contains("title=missing") && $0.contains("--title") })
        #expect(lines.contains { $0.contains("skill=<name>") && $0.contains("--thread dock:<threadId>") })
    }

    @Test(arguments: [LeadDelivery.inboundFile, .omoThread(thread: "lead")])
    func instructionsDescribeWorkingMethod(delivery: LeadDelivery) {
        var profile = self.profile
        profile.delivery = delivery
        let lines = LeadInstructions.generate(profile: profile, cliPath: cli).components(separatedBy: "\n")
        #expect(lines.contains("Working method"))
        #expect(lines.contains(
            "After every restart or context compaction, run dori boot, then re-read the dori-mode SKILL.md before acting."
        ))
        #expect(lines.contains(
            "Run at most one helper per thread at a time. Helpers only look things up and reply."
        ))
    }

    @Test func monitorAndCommandsQuoteTheCLIPath() {
        let instructions = LeadInstructions.generate(profile: profile, cliPath: "/tmp/owner's dock/dori-dock")
        let commands = instructions.components(separatedBy: "\n")
        let cli = "'/tmp/owner'\\''s dock/dori-dock'"
        #expect(commands.contains("\(cli) inbound --dori 'work'"))
        #expect(commands.contains("\(cli) history --dori 'work' --thread <threadId>"))
        for command in ["reply", "done", "rename"] {
            #expect(commands.contains { $0.hasPrefix("\(cli) \(command) --dori 'work' --thread <threadId> ") })
        }
    }
}
