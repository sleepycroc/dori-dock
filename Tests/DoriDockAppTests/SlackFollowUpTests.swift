@testable import DoriDockApp
@testable import DoriDockCore
import Foundation
import Testing

extension SlackConversationTests {
    @Test func followUpKeepsMentionBadgeAndOriginalAuthorButNotOnRequesterBubble() throws {
        let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let profile = DoriProfile(id: "work", name: "Work", workingDirectory: "~",
                                  slack: SlackSettings(appName: "App", ownerName: "Owner"))
        let store = try ThreadStore(profileId: profile.id, paths: paths)
        let root = SlackThread(threadId: "root", teamId: "T1", channelId: "C1", channelName: "dev",
                               threadTs: "10.1", requesterId: "U1", requesterName: "Sam", permalink: "",
                               createdAt: Date(timeIntervalSince1970: 10.1))
        let later = SlackThread(threadId: "new", teamId: "T1", channelId: "C1", channelName: "dev",
                                threadTs: "10.1", requesterId: "U2", requesterName: "Lee", permalink: "",
                                createdAt: Date(timeIntervalSince1970: 12.1))
        try store.recordSlackRequest(.init(link: root, ts: "10.1", text: "Question", via: .owner,
                                           mention: .personal)) { _ in }
        try store.recordSlackRequest(.init(link: later, ts: "12.1", text: "When?", via: .followUp)) { _ in }
        let messages = try store.messages(threadId: root.threadId)
        let card = SlackThreadCard(profile: profile, slackThread: root, messages: messages,
                                   todos: [], openURL: { _ in Issue.record("Unexpected URL") })
        #expect(try store.slackThreadRoutes()["root"] == .owner)
        #expect(card.showsOwnerMentionBadge)
        #expect(card.headerText == "Sam mentioned you in #dev")
        let row = MessageRow(profile: profile, message: try #require(messages.last), compact: false,
                             requesterName: root.requesterName, openURL: { _ in Issue.record("Unexpected URL") })
        #expect(!row.showsOwnerMentionBadge)
        #expect(row.ownerMentionKindCaption == nil)
    }
}
