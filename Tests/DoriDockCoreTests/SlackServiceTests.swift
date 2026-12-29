import XCTest
@testable import DoriDockCore

actor SlackFixture: SlackTransport {
    private(set) var posts: [[String: String]] = []
    private(set) var reactions: [[String: String]] = []
    private(set) var updates: [[String: String]] = []
    private(set) var joins: [String] = []
    private var errors: [String: String] = [:]
    func fail(_ method: String, code: String?) { errors[method] = code }
    private(set) var historyReads = 0
    private var responses: [String: String] = [:]
    private var replies: [String] = []
    private var rootUser = "U1"
    private var threadReplies: [String: [String]] = [:]
    private var postSecond = 10
    private var channelHistory = [
        #"{"type":"message","text":"<@U0> missed","ts":"12.000001","user":"U1"}"#,
        #"{"type":"message","text":"ordinary","ts":"11.000001","user":"U1"}"#,
    ]
    private var missingScope = false

    func setReplies(_ messages: [String]) { replies = messages }
    func setRootUser(_ user: String) { rootUser = user }
    func advanceTo(_ second: Int) { postSecond = second }
    func setMissed(_ message: String) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let event = try decoder.decode(SlackEvent.self, from: Data(message.utf8))
        if let root = event.threadTs, root != event.ts {
            threadReplies[root, default: []].append(message)
            channelHistory = event.subtype == "thread_broadcast" ? [message] : []
        } else {
            channelHistory = [message]
        }
    }
    func removeGroupScope() { missingScope = true }
    private var socketURL = "ws://127.0.0.1:0/socket?ticket=unverified"

    func respond(to token: String, with body: String) {
        responses["Bearer " + token] = body
    }

    func openSocket(at url: String) {
        socketURL = url
    }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let url = try XCTUnwrap(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String? { query.first { $0.name == key }?.value }
        let body: String
        switch url.lastPathComponent {
        case "auth.test":
            let header = try XCTUnwrap(request.value(forHTTPHeaderField: "Authorization"))
            if let response = responses[header] {
                body = response
            } else {
                switch header {
                case "Bearer xoxb-private":
                    body = #"{"ok":true,"team":"Home","team_id":"T1","user_id":"U0","bot_id":"B1","user":"Helper"}"#
                case "Bearer xapp-private":
                    body = #"{"ok":true,"api_app_id":"A1"}"#
                case "Bearer xoxp-private":
                    body = #"{"ok":true,"team_id":"T1","user_id":"UOWNER","app_id":"A1"}"#
                default: body = #"{"ok":false,"error":"invalid_auth"}"#
                }
            }
        case "apps.connections.open":
            body = #"{"ok":true,"url":"\#(socketURL)"}"#
        case "users.info":
            let id = try XCTUnwrap(value("user"))
            let team = id == "UOTHER" ? "T2" : "T1"
            body = """
            {"ok":true,"user":{"id":"\(id)","team_id":"\(team)","name":"Sam","is_restricted":\(id == "U2"),
            "is_stranger":\(id == "UOTHER"),"deleted":\(id == "UOLD"),"is_bot":\(id == "UBOT" || id == "U0"),
            "profile":{"display_name":"\(id == "U3" ? "Lee" : "")","api_app_id":\(id == "U0" ? "\"A1\"" : "null")}}}
            """
        case "usergroups.list":
            guard request.httpMethod == "GET", value("include_users") == "true",
                  request.value(forHTTPHeaderField: "Authorization") == "Bearer xoxb-private" else {
                throw SlackError.invalidResponse
            }
            body = missingScope ? #"{"ok":false,"error":"missing_scope"}"# : """
            {"ok":true,"usergroups":[{"id":"S1","handle":"devs","name":"Devs","users":["U3","U1"]},
                                     {"id":"S2","handle":"ops","name":"Ops","users":["U1"]}]}
            """
        case "users.conversations":
            body = #"{"ok":true,"channels":[{"id":"C1","name":"dev","is_private":false}]}"#
        case "conversations.list":
            XCTAssertEqual(value("types"), "public_channel")
            body = #"{"ok":true,"channels":[{"id":"C9","name":"news","is_member":false,"is_private":false}]}"#
        case "conversations.open", "conversations.join", "chat.update":
            let fields = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            XCTAssertEqual(request.httpMethod, "POST")
            switch url.lastPathComponent {
            case "conversations.open":
                XCTAssertEqual(fields, ["users": "U1"])
                body = #"{"ok":true,"channel":{"id":"D7"}}"#
            case "conversations.join":
                joins.append(try XCTUnwrap(fields["channel"]))
                body = #"{"ok":true,"channel":{"id":"C9","name":"news","is_member":true,"is_private":false}}"#
            default:
                updates.append(fields)
                body = #"{"ok":true,"channel":"C1","ts":"11.000001","message":{"type":"message","text":"edited"}}"#
            }
        case "conversations.info":
            let id = try XCTUnwrap(value("channel"))
            body = #"{"ok":true,"channel":{"id":"\#(id)","name":"dev","is_private":false,"is_member":\#(id != "C9")}}"#
        case "conversations.replies":
            let ts = try XCTUnwrap(value("ts"))
            let root = #"{"type":"message","user":"\#(rootUser)","ts":"\#(ts)","thread_ts":"\#(ts)","text":"Status?"}"#
            let messages = [root] + (threadReplies[ts] ?? []) + replies
            body = #"{"ok":true,"messages":[\#(messages.joined(separator: ","))]}"#
        case "conversations.history":
            historyReads += 1
            body = #"{"ok":true,"messages":[\#(channelHistory.joined(separator: ","))]}"#
        case "chat.getPermalink":
            body = #"{"ok":true,"permalink":"https://example.slack.com/archives/C1/p1"}"#
        case "reactions.add":
            XCTAssertEqual(request.httpMethod, "POST")
            reactions.append(try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody)))
            body = #"{"ok":true}"#
        case "chat.postMessage":
            let post = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            posts.append(post)
            let channel = try XCTUnwrap(post["channel"])
            postSecond += 1
            let ts = "\(postSecond).000001"
            var message = ["type": "message", "ts": ts, "text": try XCTUnwrap(post["text"])]
            message["thread_ts"] = post["thread_ts"]
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer xoxb-private" {
                message["bot_id"] = "B1"
                message["user"] = "U0"
            } else {
                message["user"] = "UOWNER"
            }
            let json = String(decoding: try JSONEncoder().encode(message), as: UTF8.self)
            if let root = post["thread_ts"], errors[url.lastPathComponent] == nil {
                threadReplies[root, default: []].append(json)
            }
            body = #"{"ok":true,"ts":"\#(ts)","channel":"\#(channel)","message":\#(json)}"#
        default: throw SlackError.invalidResponse
        }
        let response = errors[url.lastPathComponent].map { #"{"ok":false,"error":"\#($0)"}"# } ?? body
        return (Data(response.utf8), try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200,
                                                               httpVersion: nil, headerFields: nil)))
    }
}

@MainActor
final class SlackServiceTests: XCTestCase {
    let paths = DockPaths(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let transport = SlackFixture()
    var api: SlackAPI { SlackAPI(transport: transport) }
    var settings: SettingsStore { SettingsStore(paths: paths, locations: .init()) }
    var profile = DoriProfile(id: "a", name: "Work", workingDirectory: "~", slack: .init(appName: "App", ownerName: "Me"))

    func service(omo: OmoClient = OmoClient(executable: nil)) async throws -> SlackService {
        try settings.save(.init(profiles: [profile]))
        try SlackCredentialStore(paths: paths, profileId: "a").save(kind: .bot, token: "xoxb-private")
        let account = try SlackAccount(profile: profile, paths: paths)
        return try await SlackService(account: account, api: api, omo: omo)
    }

    func event(_ json: String = #"{"type":"app_mention","channel":"C1","ts":"2.1","user":"U1","text":"<@U0> status?"}"#)
        throws -> SlackEvent {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(SlackEvent.self, from: Data(json.utf8))
    }

    func testMentionDeduplicatesAndFollowUpUsesSameThread() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        let store = app.threads.store
        let first = try event()
        async let live: Void = app.ingest(first)
        async let replay: Void = app.ingest(first)
        _ = try await (live, replay)
        let thread = try XCTUnwrap(store.threads().first)
        XCTAssertEqual(thread.title, "Sam in #dev")
        XCTAssertEqual(thread.status, .working)
        XCTAssertEqual(try store.slackThread(threadId: thread.id)?.permalink, "https://example.slack.com/archives/C1/p1")
        let log = try String(contentsOf: paths.inboundFile("a"), encoding: .utf8)
        XCTAssertEqual(log.split(separator: "\n").count, 1)
        XCTAssertTrue(log.hasSuffix(" slack \"status?\" from=U1 channel=C1\n"))
        try await app.ingest(event("""
            {"type":"app_mention","channel":"C1","ts":"3.2","thread_ts":"2.1","user":"U1","text":"again"}
            """))
        XCTAssertEqual(try store.threads().count, 1)
        let messages = try store.messages(threadId: thread.id)
        XCTAssertEqual(messages.map(\.text), ["status?", "again"])
        XCTAssertEqual(messages.map(\.role), [.requester, .requester])
    }

    func testMembersExcludeGuestsAndDirectMessagesUseOmo() async throws {
        profile.slack?.whoCanAsk = .members
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let guest = try event("""
            {"type":"message","channel_type":"im","channel":"D1","ts":"3","user":"U2","text":"hi"}
            """)
        let app = try await service()
        try await app.ingest(guest)
        XCTAssertTrue(try app.threads.store.threads().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: paths.inboundFile("a").path))
        let omo = try FakeOmo()
        defer { omo.remove() }
        profile.delivery = .omoThread(thread: "lead")
        profile.slack?.whoCanAsk = .membersAndGuests
        let allowed = try await service(omo: omo.client)
        try await allowed.ingest(guest)
        XCTAssertEqual(try allowed.threads.store.threads().first?.title, "Sam (DM)")
        XCTAssertEqual(try omo.arguments()?.last?.hasSuffix(" slack \"hi\" from=U2 channel=D1"), true)
    }

    func testCatchUpReplaysOnlyUnseenMentionsAndOffSkipsHistory() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        let store = app.threads.store
        try store.advanceSlackCursor(channelId: "C1", ts: "10.0")
        try await app.catchUp()
        try await app.catchUp()
        let thread = try XCTUnwrap(store.threads().first)
        XCTAssertEqual(try store.messages(threadId: thread.id).map(\.text), ["missed"])
        profile.slack?.catchUpWhenOffline = false
        let off = try await service()
        let before = await transport.historyReads
        try await off.catchUp()
        let after = await transport.historyReads
        XCTAssertEqual(after, before)
    }

    func testReplyPostsToRootAndStoresAnswerAndOpenTodo() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        let app = try await service()
        try await app.ingest(event())
        let store = app.threads.store
        let id = try XCTUnwrap(store.threads().first?.id)
        try await app.reply(.init(thread: "dock:" + id, text: "Passed on", todo: "Deploy", asOwner: false))
        let posts = await transport.posts
        XCTAssertEqual(posts, [["channel": "C1", "thread_ts": "2.1", "text": "Passed on"]])
        let answer = try XCTUnwrap(store.messages(threadId: id).last)
        XCTAssertEqual(answer.role, .dori)
        XCTAssertEqual(answer.source, .slack)
        let todo = try XCTUnwrap(store.slackTodos(threadId: id).first)
        XCTAssertEqual(todo.status, .open)
        XCTAssertEqual(todo.text, "Deploy")
        try store.completeSlackTodo(threadId: id, todoId: todo.id)
        XCTAssertEqual(try store.slackTodos(threadId: id).first?.status, .done)
    }
}
