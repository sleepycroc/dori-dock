import XCTest
@testable import DoriDockCore

final class DefaultRuleTests: XCTestCase {
    func testLiveSettingsAreTheOnlySourceForSlackKnobs() throws {
        var p = DoriProfile(id: "a", name: "QA", workingDirectory: "~", slack: .init(appName: "Bot", ownerName: "Owner"))
        XCTAssertEqual(p.rules.map(\.id), DefaultRule.allCases.map(\.rawValue))
        XCTAssertEqual(p.rules.map(\.enabled), [true, false, true, true, true])
        XCTAssertEqual(p.rules.map(\.actionName), ["reply", "notifyOnly", "workNow", "workNow", "todo"])
        try p.setDefaultRule(.owner, enabled: true, action: "reply")
        XCTAssertEqual(p.slack?.ownerMention.enabled, true)
        XCTAssertEqual(p.slack?.ownerMode.replyMode, .answerAndNotify)
        try p.setDefaultRule(.work, action: "decline")
        XCTAssertEqual(p.slack?.capabilities.requests.defaultAction, .decline)
        XCTAssertEqual(p.rules.last?.actionName, "decline")
        p.slack?.capabilities.requests.defaultAction = .now
        XCTAssertEqual(p.rules.last?.action, .workNow)
        try p.setDefaultRule(.command, enabled: false)
        XCTAssertEqual(p.slack?.capabilities.ownerCommands.directMessage, false)
        XCTAssertEqual(p.slack?.capabilities.ownerCommands.appMention, false)
        XCTAssertNil(p.blocks)
        p.slack?.capabilities.ownerCommands.directMessage = true
        try p.setDefaultRule(.command, placement: .newConversation)
        XCTAssertTrue(p.rules[3].enabled)
        XCTAssertEqual(p.slack?.capabilities.ownerCommands.appMention, false)
        XCTAssertEqual(p.rules[3].placement, .newConversation)
        for key in [DefaultRule.app, .post, .work] {
            try p.setDefaultRule(key, enabled: false)
            XCTAssertEqual(p.rules.first { $0.id == key.rawValue }?.enabled, false)
        }
    }
}
