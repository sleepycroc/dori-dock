import XCTest
@testable import DoriDockCore

final class SlackManifestTests: XCTestCase {
    func testBotScopesFollowPostingReadAndReceiptCapabilitiesIndependently() throws {
        struct Manifest: Decodable {
            struct OAuth: Decodable { let scopes: [String: [String]] }
            let oauth_config: OAuth
        }
        var settings = SlackSettings(appName: "App", ownerName: "Me")
        func scopes() throws -> Set<String> {
            let value = try JSONDecoder().decode(Manifest.self, from: Data(settings.manifest().utf8))
            return Set(try XCTUnwrap(value.oauth_config.scopes["bot"]))
                .intersection(["reactions:write", "chat:write.public", "im:write", "channels:join"])
        }
        XCTAssertEqual(try scopes(), ["reactions:write", "chat:write.public", "im:write"])
        settings.capabilities.receipt = false
        XCTAssertEqual(try scopes(), ["chat:write.public", "im:write"])
        settings.capabilities.postFirst = false
        XCTAssertEqual(try scopes(), [])
        settings.readScope = .publicChannels
        XCTAssertEqual(try scopes(), ["channels:join"])
    }

    func testChannelEventsAreAlwaysSubscribedButGroupScopeRequiresOwnerMentions() throws {
        struct Manifest: Decodable {
            struct OAuth: Decodable { let scopes: [String: [String]] }
            struct Settings: Decodable { let event_subscriptions: [String: [String]] }
            let oauth_config: OAuth
            let settings: Settings
        }
        var slack = SlackSettings(appName: "App", ownerName: "Owner")
        slack.ownerMention.ownerUserId = "U1"
        for enabled in [false, true] {
            slack.ownerMention.enabled = enabled
            let result = try JSONDecoder().decode(Manifest.self, from: Data(slack.manifest().utf8))
            XCTAssertEqual(result.settings.event_subscriptions["bot_events"],
                           ["app_mention", "message.im", "message.channels", "message.groups"])
            XCTAssertEqual(result.oauth_config.scopes["bot"]?.contains("usergroups:read"), enabled)
        }
    }

    private func botName(for appName: String) throws -> String {
        struct Manifest: Decodable {
            struct Display: Decodable { let name: String }
            struct Features: Decodable {
                struct Bot: Decodable { let display_name: String }
                let bot_user: Bot
            }
            let display_information: Display
            let features: Features
        }
        let json = try SlackSettings(appName: appName, ownerName: "Owner").manifest()
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(json.utf8))
        XCTAssertEqual(manifest.display_information.name, appName)
        return manifest.features.bot_user.display_name
    }

    func testRomanizesOnlyTheBotName() throws {
        XCTAssertEqual(try botName(for: "고도리"), "godori")
        XCTAssertEqual(try botName(for: "한글"), "hangeul")
    }

    func testRomanizesDecomposedHangul() throws {
        let decomposed = "\u{1100}\u{1169}\u{1103}\u{1169}\u{1105}\u{1175}"
        XCTAssertEqual(try botName(for: decomposed), "godori")
    }

    func testSuffixesReservedNamesAfterNormalization() throws {
        XCTAssertEqual(try botName(for: "Sláckbót"), "slackbot-bot")
        XCTAssertEqual(try botName(for: "Ｅｖｅｒｙｏｎｅ"), "everyone-bot")
        XCTAssertEqual(try botName(for: "자"), "ja-bot")
        XCTAssertEqual(try botName(for: "Here"), "here-bot")
    }

    func testNormalizesMixedNamesAndDiacritics() throws {
        XCTAssertEqual(try botName(for: "고도리 Bot 2"), "godori-bot-2")
        XCTAssertEqual(try botName(for: "Café Dori"), "cafe-dori")
        XCTAssertEqual(try botName(for: "._-Dori_2.0 !🤖 Bot-._"), "dori_2.0-bot")
    }

    func testLimitsBotNameTo21CharactersAndTrimsExposedSeparators() throws {
        XCTAssertEqual(try botName(for: "A Very Long Assistant Name For Slack"), "a-very-long-assistant")
        XCTAssertEqual(try botName(for: "12345678901234567890 Bot"), "12345678901234567890")
    }

    func testFallsBackWhenNoUsableCharactersRemain() throws {
        XCTAssertEqual(try botName(for: "🤖!!!"), "dori-bot")
        XCTAssertEqual(try botName(for: "   "), "dori-bot")
    }
}
