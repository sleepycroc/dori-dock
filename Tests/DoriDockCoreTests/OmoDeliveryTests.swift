import DoriDockCore
import Foundation
import Testing

struct OmoDeliveryTests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var paths: DockPaths { DockPaths(root: home) }

    private func omoService(
        _ omo: FakeOmo, mode: LeadSendMode = .steer, environment: [String: String] = [:]
    ) throws -> ThreadService {
        let profile = DoriProfile(
            id: "work", name: "Work", workingDirectory: "~", stateDirOverride: "~/state",
            delivery: .omoThread(thread: "lead-thread", mode: mode, environment: environment)
        )
        return try ThreadService(
            profile: profile, paths: paths, locations: ProfileLocations(homeDirectory: home.path),
            omo: omo.client, now: { Date(timeIntervalSince1970: 100) }
        )
    }

    private func inboundService() throws -> ThreadService {
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~", stateDirOverride: "~/state")
        return try ThreadService(profile: profile, paths: paths, locations: ProfileLocations(homeDirectory: home.path))
    }

    private func cleanUp() {
        do { try FileManager.default.removeItem(at: home) }
        catch { Issue.record(error) }
    }

    @Test func omoDeliverySendsTheInboundLineToTheLeadThreadInsteadOfTheFile() throws {
        defer { cleanUp() }
        let omo = try FakeOmo()
        defer { omo.remove() }
        let app = try omoService(omo, mode: .followUp)
        let id = try app.send(text: "build \"all\"", source: .text)
        let message = try #require(try app.store.messages(threadId: id).first)
        #expect(try omo.arguments() == [
            "thread", "send", "--all-scope", "--json", "--mode", "follow_up", "--idempotency-key", message.id,
            "lead-thread", #"INBOUND dock work \#(id) 1970-01-01T00:01:40Z owner "build \"all\"""#,
        ])
        #expect(message.text == "build \"all\"")
        #expect(!FileManager.default.fileExists(atPath: paths.inboundFile("work").path))
        try app.send(text: "now", source: .voice, threadId: "dock:\(id)", mode: .steer)
        #expect(try omo.arguments()?[5] == "auto")
        #expect(try app.store.messages(threadId: id).map(\.text) == ["build \"all\"", "now"])
    }

    @Test func profileEnvironmentGoesWithEachSend() throws {
        defer { cleanUp() }
        let omo = try FakeOmo()
        defer { omo.remove() }
        try omoService(omo, environment: ["OMO_GPT_ACCOUNT": "dock-test"]).send(text: "hi", source: .text)
        #expect(omo.environment()?.contains("OMO_GPT_ACCOUNT=dock-test") == true)
    }

    @Test func rejectedOmoDeliveryStoresNothing() throws {
        defer { cleanUp() }
        let omo = try FakeOmo(exitStatus: 1, stdout: #"{"kind":"error","error":{"code":"not_found","message":"gone"}}"#)
        defer { omo.remove() }
        let app = try omoService(omo)
        try app.reply(threadId: "existing", text: "Ready?")
        let history = try app.store.messages(threadId: "existing")
        #expect(throws: OmoError.failed(command: "send", reason: "gone")) {
            try app.send(text: "go", source: .text)
        }
        #expect(throws: OmoError.failed(command: "send", reason: "gone")) {
            try app.send(text: "go", source: .text, threadId: "existing")
        }
        #expect(try app.store.threads().map(\.id) == ["existing"])
        #expect(try app.store.messages(threadId: "existing") == history)
        #expect(try app.store.thread(id: "existing")?.status == .waiting)
    }

    @Test func messageModeUsesTheChoiceThenTheProfileAndTheShortcutFlipsIt() {
        let omo = LeadDelivery.omoThread(thread: "lead", mode: .steer)
        #expect(omo.sendMode(choice: nil, alternate: false) == .steer)
        #expect(omo.sendMode(choice: nil, alternate: true) == .followUp)
        #expect(omo.sendMode(choice: .followUp, alternate: false) == .followUp)
        #expect(omo.sendMode(choice: .followUp, alternate: true) == .steer)
        for choice in [nil, LeadSendMode.steer, .followUp] {
            for alternate in [false, true] {
                #expect(LeadDelivery.inboundFile.sendMode(choice: choice, alternate: alternate) == nil)
            }
        }
    }

    @Test func sendModeNeedsOmoDelivery() throws {
        defer { cleanUp() }
        let app = try inboundService()
        #expect(throws: ThreadServiceError.sendModeNeedsOmoThread) {
            try app.send(text: "go", source: .text, mode: .followUp)
        }
        #expect(try app.store.threads().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: paths.inboundFile("work").path))
    }
}
