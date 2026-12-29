import XCTest
@testable import DoriDockCore

final class BlockModelTests: XCTestCase {
    func testLegacyProfileAndRuleRoundTrip() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var profile = DoriProfile(id: "qa", name: "QA", workingDirectory: "~")
        let legacy = try encoder.encode(profile)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("\"blocks\""))
        XCTAssertEqual(try encoder.encode(JSONDecoder().decode(DoriProfile.self, from: legacy)), legacy)
        var rule = DockRule(name: "Release", when: .prOpened, action: .watch, does: String(repeating: "a", count: 501))
        XCTAssertEqual(rule.does.count, 500)
        rule.does = "xapp-fake"
        XCTAssertEqual(rule.does, "[redacted]")
        profile.blocks = DockBlocks()
        profile.blocks?.rules = [rule]
        XCTAssertEqual(try JSONDecoder().decode(DoriProfile.self, from: encoder.encode(profile)), profile)
    }
}
