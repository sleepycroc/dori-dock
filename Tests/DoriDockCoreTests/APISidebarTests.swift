@testable import DoriDockCore
import Foundation
import Testing

extension APICommandTests {
    @Test(arguments: ["U0123456789", "W01TEAM42", "B01BOT42", "  "])
    func slackSenderIsNullWithoutDisplayNameInListAndDetail(storedName: String) throws {
        defer { cleanUp() }
        let service = try ThreadService(profile: profile, paths: paths)
        let link = SlackThread(threadId: "s", teamId: "T", channelId: "C", channelName: "dev",
                               threadTs: "100", requesterId: "U0123456789", requesterName: storedName,
                               permalink: "", createdAt: Date(timeIntervalSince1970: 100))
        try service.store.recordSlackRequest(.init(link: link, ts: "100", text: "Question")) { _ in }
        try service.rename(threadId: "s", title: "Renamed")

        let row = try #require((try api("threads")["threads"] as? [Object])?.first)
        let detail = try #require(try api("messages", "--thread", "s")["thread"] as? Object)
        #expect(row["slackSenderName"] is NSNull)
        #expect(detail["slackSenderName"] is NSNull)
        #expect(try service.store.slackThread(threadId: "s")?.senderSubtitleLabel == storedName)
    }

    @Test func viewsKeepSavedOrderRepeatedMembershipAndEmptyViews() throws {
        defer { cleanUp() }
        var blocks = DockBlocks()
        blocks.views = [
            DockView(id: "teams", name: "Teams", filter: .init(placements: [.main]), groupByLabelPrefix: "team:"),
            DockView(id: "done", name: "Finished", filter: .init(statuses: ["done"])),
        ]
        var work = profile
        work.blocks = blocks
        try SettingsStore(paths: paths, locations: .init()).save(DockSettings(profiles: [work]))
        let store = try ThreadStore(profileId: id, paths: paths)
        let date = Date(timeIntervalSince1970: 100)
        for (key, labels) in [("b", ["team:z", "team:a"]), ("a", ["team:z"]), ("c", [])] {
            try store.createThread(.init(id: key, createdAt: date, updatedAt: date, labels: labels))
        }
        try store.createThread(.init(id: "hidden", createdAt: date, updatedAt: date, placement: .slackDori))

        let views = try #require(try api("views")["views"] as? [Object])
        #expect(views.compactMap { $0["id"] as? String } == ["teams", "done"])
        #expect(views.first?["builtin"] as? Bool == false)
        #expect(views.last?["name"] as? String == "Finished")
        #expect(views.last?["builtin"] as? Bool == true)
        #expect((views.last?["groups"] as? [Object])?.isEmpty == true)
        let groups = try #require(views.first?["groups"] as? [Object])
        #expect(groups.compactMap { $0["title"] as? String } == ["a", "z", "Other"])
        #expect(groups.compactMap { $0["threadIds"] as? [String] } == [["b"], ["a", "b"], ["c"]])
    }

    @Test func slackRowUsesLatestExplicitRouteAndResolvedStatusInListAndDetail() throws {
        defer { cleanUp() }
        var blocks = DockBlocks()
        blocks.statuses = [.init(id: "review", name: "In review")]
        var work = profile
        work.blocks = blocks
        try SettingsStore(paths: paths, locations: .init()).save(DockSettings(profiles: [work]))
        let store = try ThreadStore(profileId: id, paths: paths)
        let date = Date(timeIntervalSince1970: 100)
        let link = SlackThread(threadId: "s", teamId: "T", channelId: "C", channelName: "dev",
                               threadTs: "100", requesterId: "U", requesterName: "Sam", permalink: "", createdAt: date)
        try store.recordSlackRequest(.init(link: link, ts: "100", text: "Question", via: .both)) { _ in }
        try store.recordSlackRequest(.init(link: link, ts: "101", text: "More", via: .followUp)) { _ in }
        try store.recordSlackReply(.init(id: "r", threadId: "s", role: .dori, text: "OK",
                                         source: .slack, createdAt: date), todo: "Check")
        try store.setCustomStatus(threadId: "s", statusId: "review")

        let row = try #require((try api("threads")["threads"] as? [Object])?.first)
        let detail = try #require(try api("messages", "--thread", "s")["thread"] as? Object)
        #expect(row as NSDictionary == detail as NSDictionary)
        #expect(row["slackSenderName"] as? String == "Sam")
        #expect(row["slackChannelName"] as? String == "#dev")
        #expect(row["slackOwnerMention"] as? Bool == true)
        #expect(row["slackLinked"] as? Bool == true)
        #expect(row["openTodoCount"] as? Int == 1)
        #expect(row["customStatusLabel"] as? String == "In review")
        #expect(row["customStatusColor"] as? String == "purple")
        #expect(row["labels"] as? [String] == ["channel:dev", "source:slack"])
        let views = try #require(try api("views")["views"] as? [Object])
        let group = try #require((views.first?["groups"] as? [Object])?.first)
        #expect(group["id"] as? String == "__ungrouped__")
        #expect(group["title"] is NSNull)
        #expect(group["threadIds"] as? [String] == ["s"])
    }
}
