import DoriDockCore
import Foundation
import Testing

struct InboundWriterTests {
    private static func message(_ text: String) -> DockMessage {
        DockMessage(id: "msg", threadId: "42", role: .owner, text: text, source: .text, createdAt: Date(timeIntervalSince1970: 0))
    }

    @Test func onlyClosedLanesReopenAndOwnerTextStaysOneJSONString() throws {
        let message = Self.message("say \"hi\"\r\n$(date) \\ reopen=fake")
        let prefix = "INBOUND dock work 42 1970-01-01T00:00:00Z owner "
        for status in LaneRecord.Status.allCases {
            let lane = LaneLink(laneKey: "job", laneStatus: status.rawValue)
            let line = try InboundLine(doriId: "work", message: message, lane: lane).encoded()
            let suffix = status == .closed ? " reopen=job" : ""
            #expect(line.hasPrefix(prefix))
            #expect(line.hasSuffix(suffix))
            #expect(line.firstIndex(where: { $0.isNewline }) == nil)
            let payload = line.dropFirst(prefix.count).dropLast(suffix.count)
            #expect(try JSONDecoder().decode(String.self, from: Data(payload.utf8)) == message.text)
        }
    }

    @Test(arguments: [
        ("wis", "wis"), ("WYM please", "wym"), ("run wis: plan", nil), ("(wym)", "wym"),
        ("wisdom", nil), ("wymm", nil), ("swis", nil), ("wis_x", nil), ("wis2", nil),
        ("wis then wym", "wym"), ("wym then wis", "wis"), ("wis wym WIS", "wis"),
        ("wym fix the build", "wym"), ("start wym.", "wym"), ("wym!", "wym"), ("  Wis  ", "wis"),
        ("이제 구현 시작 wym.", "wym"), ("wym 그래 그럼 그렇게 스킬 수정 ㄱㄱ", "wym"), ("wis 스킬 설명좀 해줘", "wis"),
        ("please explain wis to me", nil), ("스킬 wym 의 역할 알려줘", nil),
    ])
    func firstOrLastSkillWordKeepsOwnerText(text: String, expected: String?) throws {
        let line = try InboundLine(doriId: "work", message: Self.message(text)).encoded()
        let suffix = expected.map { " skill=\($0)" } ?? ""
        #expect(line.hasSuffix("\"\(suffix)"))
        let payload = line.drop(while: { $0 != "\"" }).dropLast(suffix.count)
        #expect(try JSONDecoder().decode(String.self, from: Data(payload.utf8)) == text)
    }

    @Test(arguments: [false, true])
    func closedLaneReopensBeforeSkillAndMissingTitle(needsTitle: Bool) throws {
        let lane = LaneLink(laneKey: "job", laneStatus: "closed")
        let message = Self.message("wym")
        let line = try InboundLine(doriId: "work", message: message, lane: lane, needsTitle: needsTitle).encoded()
        let suffix = needsTitle ? " reopen=job skill=wym title=missing" : " reopen=job skill=wym"
        #expect(line.hasSuffix("\"\(suffix)"))
        let payload = line.drop(while: { $0 != "\"" }).dropLast(suffix.count)
        #expect(try JSONDecoder().decode(String.self, from: Data(payload.utf8)) == message.text)
    }

    @Test func openLaneOnlyAddsSkill() throws {
        let lane = LaneLink(laneKey: "job", laneStatus: "working")
        let line = try InboundLine(doriId: "work", message: Self.message("wis"), lane: lane).encoded()
        #expect(line.hasSuffix("\" skill=wis"))
    }

    @Test func invalidProfileCannotEscapeInboxRoot() throws {
        let line = InboundLine(doriId: "../other", message: Self.message("test"))
        #expect(throws: InboundError.self) { try line.encoded() }
    }

    @Test func concurrentAppendsKeepEachLongMessageIntactExactlyOnce() async throws {
        let home = try adapterHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let paths = DockPaths(root: home)
        let writer = InboundWriter(paths: paths)
        let texts = (0..<64).map { String(repeating: "owner-\($0):", count: 2048) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for text in texts {
                group.addTask {
                    try writer.append(InboundLine(doriId: "work", message: Self.message(text)))
                }
            }
            try await group.waitForAll()
        }
        let contents = try String(contentsOf: paths.inboundFile("work"), encoding: .utf8)
        let expected = texts.map { "INBOUND dock work 42 1970-01-01T00:00:00Z owner \"\($0)\"" }
        try #require(contents.hasSuffix("\n"))
        let lines = contents.dropLast().split(separator: "\n", omittingEmptySubsequences: false)
        try #require(lines.count == texts.count)
        #expect(lines.map(String.init).sorted() == expected.sorted())
    }
}
