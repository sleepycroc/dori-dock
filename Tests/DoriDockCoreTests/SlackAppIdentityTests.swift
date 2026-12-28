import Network
import XCTest
@testable import DoriDockCore

extension SlackServiceTests {
    func testUnverifiedAppTokenCannotBindProfile() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        let credentials = SlackCredentialStore(paths: paths, profileId: "a")
        try credentials.save(kind: .bot, token: "xoxb-private")
        try credentials.save(kind: .app, token: "xapp-other")
        for body in [
            #"{"ok":false,"error":"not_allowed_token_type"}"#,
            #"{"ok":true,"team_id":"T1"}"#,
            #"{"ok":true,"api_app_id":"A999"}"#,
        ] {
            await transport.respond(to: "xapp-other", with: body)
            let result = await command(["status"])
            XCTAssertEqual(result.exitCode, 1)
            XCTAssertTrue(result.stdout.isEmpty)
            XCTAssertNil(try settings.load().profiles.first?.slack?.appId)
        }
    }

    func testOpaqueAppIDInSocketURLIsNotAnIdentityMismatch() async throws {
        defer { try? FileManager.default.removeItem(at: paths.root) }
        try settings.save(.init(profiles: [profile]))
        let credentials = SlackCredentialStore(paths: paths, profileId: "a")
        try credentials.save(kind: .bot, token: "xoxb-private")
        try credentials.save(kind: .app, token: "xapp-private")
        await transport.respond(to: "xapp-private", with: #"{"ok":false,"error":"not_allowed_token_type"}"#)

        let websocket = NWParameters.tcp
        websocket.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        websocket.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: websocket)
        defer { listener.cancel() }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            let text = NWConnection.ContentContext(identifier: "hello",
                                                   metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
            connection.send(content: Data(#"{"type":"hello","connection_info":{"app_id":"A1"}}"#.utf8),
                            contentContext: text, completion: .idempotent)
        }
        let ready = expectation(description: "listener ready")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.start(queue: .global())
        await fulfillment(of: [ready], timeout: 5)
        let port = try XCTUnwrap(listener.port).rawValue
        let hash = String(repeating: "0f", count: 32)
        await transport.openSocket(at: "ws://127.0.0.1:\(port)/link/?ticket=t&app_id=\(hash)")

        _ = try await SlackAccount(profile: profile, paths: paths).status(api: api)
        XCTAssertEqual(try settings.load().profiles.first?.slack?.appId, "A1")
    }
}
